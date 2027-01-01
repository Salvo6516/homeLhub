#include "drag_source.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <objidl.h>
#include <shlobj.h>
#include <shlwapi.h>

#include <algorithm>
#include <atomic>
#include <cstring>
#include <iterator>
#include <map>
#include <memory>
#include <string>
#include <utility>
#include <vector>

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

// Everything runs on the main thread: COM brings the calls of File Explorer there too.
struct Item {
  int64_t id = 0, size = 0, mtime = 0, gen = 0;
  std::wstring name;
  bool is_dir = false, listed = false, requested = false, failed = false;
  std::vector<std::shared_ptr<Item>> children;
  HANDLE file = INVALID_HANDLE_VALUE;

  void Close() {
    if (file != INVALID_HANDLE_VALUE) ::CloseHandle(file);
    file = INVALID_HANDLE_VALUE;
  }
  ~Item() { Close(); }
};
using ItemPtr = std::shared_ptr<Item>;

std::map<int64_t, std::weak_ptr<Item>> g_items;
std::unique_ptr<flutter::MethodChannel<EncodableValue>> g_channel;
std::vector<ItemPtr> g_pending;
HWND g_view = nullptr;
HWND g_window = nullptr;
constexpr UINT kStartDrag = WM_APP + 1;

void Notify(const char* what, const Item& item) {
  if (!g_channel) return;
  g_channel->InvokeMethod(what, std::make_unique<EncodableValue>(EncodableMap{
                                    {EncodableValue("id"), EncodableValue(item.id)},
                                    {EncodableValue("gen"), EncodableValue(item.gen)}}));
}

void ReportError(const char* text) {
  if (g_channel) g_channel->InvokeMethod("error", std::make_unique<EncodableValue>(text));
}

// Waits without blocking: Dart and the network live on this same thread.
template <typename Condition>
bool WaitFor(Condition ready) {
  while (!ready()) {
    if (!g_channel) return false;
    ::MsgWaitForMultipleObjectsEx(0, nullptr, 10, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
    MSG msg;
    while (::PeekMessage(&msg, nullptr, 0, 0, PM_REMOVE)) {
      if (msg.message == WM_QUIT) {
        ::PostQuitMessage(static_cast<int>(msg.wParam));
        return false;
      }
      ::TranslateMessage(&msg);
      ::DispatchMessage(&msg);
    }
  }
  return true;
}

void Request(const char* what, Item& item) {
  if (item.failed) {  // new attempt after an error
    item.failed = item.requested = false;
    item.gen++;
  }
  if (!item.requested) {
    item.requested = true;
    Notify(what, item);
  }
}

bool WaitListed(const ItemPtr& item) {
  if (item->listed) return true;
  Request("list", *item);
  return WaitFor([&] { return item->listed || item->failed; }) && item->listed;
}

int64_t Available(const Item& item) {
  LARGE_INTEGER size;
  return item.file != INVALID_HANDLE_VALUE && ::GetFileSizeEx(item.file, &size)
             ? size.QuadPart
             : -1;
}

// Content of a file, read from the local copy while it grows.
class RemoteStream : public IStream {
 public:
  explicit RemoteStream(ItemPtr item) : item_(std::move(item)) {}

  STDMETHODIMP QueryInterface(REFIID iid, void** out) override {
    if (out == nullptr) return E_POINTER;
    if (iid == IID_IUnknown || iid == IID_ISequentialStream || iid == IID_IStream) {
      *out = static_cast<IStream*>(this);
      AddRef();
      return S_OK;
    }
    *out = nullptr;
    return E_NOINTERFACE;
  }
  STDMETHODIMP_(ULONG) AddRef() override { return ++refs_; }
  STDMETHODIMP_(ULONG) Release() override {
    const ULONG left = --refs_;
    if (left == 0) delete this;
    return left;
  }

  STDMETHODIMP Read(void* buffer, ULONG count, ULONG* read) override {
    if (read != nullptr) *read = 0;
    if (buffer == nullptr) return STG_E_INVALIDPOINTER;
    const int64_t want = std::min<int64_t>(count, item_->size - position_);
    if (want <= 0) return count == 0 ? S_OK : S_FALSE;
    AddRef();  // messages are handled while waiting: the reader could leave us
    const HRESULT result = ReadAvailable(buffer, static_cast<DWORD>(want), read);
    Release();
    return result == S_OK && want < count ? S_FALSE : result;
  }

  STDMETHODIMP Seek(LARGE_INTEGER move, DWORD origin, ULARGE_INTEGER* now) override {
    int64_t base = 0;
    if (origin == STREAM_SEEK_CUR) base = position_;
    else if (origin == STREAM_SEEK_END) base = item_->size;
    else if (origin != STREAM_SEEK_SET) return STG_E_INVALIDFUNCTION;
    if (base + move.QuadPart < 0) return STG_E_INVALIDFUNCTION;
    position_ = base + move.QuadPart;
    if (now != nullptr) now->QuadPart = static_cast<ULONGLONG>(position_);
    return S_OK;
  }

  STDMETHODIMP CopyTo(IStream* target, ULARGE_INTEGER count, ULARGE_INTEGER* read,
                      ULARGE_INTEGER* written) override {
    if (target == nullptr) return STG_E_INVALIDPOINTER;
    ULONGLONG total_read = 0, total_written = 0;
    HRESULT result = S_OK;
    std::vector<BYTE> block(1 << 16);
    while (total_read < count.QuadPart) {
      const ULONG ask = static_cast<ULONG>(
          std::min<ULONGLONG>(block.size(), count.QuadPart - total_read));
      ULONG got = 0, put = 0;
      result = Read(block.data(), ask, &got);
      if (FAILED(result) || got == 0) break;
      total_read += got;
      result = target->Write(block.data(), got, &put);
      total_written += put;
      if (FAILED(result)) break;
    }
    if (read != nullptr) read->QuadPart = total_read;
    if (written != nullptr) written->QuadPart = total_written;
    return FAILED(result) ? result : S_OK;
  }

  STDMETHODIMP Stat(STATSTG* stat, DWORD flags) override {
    if (stat == nullptr) return STG_E_INVALIDPOINTER;
    *stat = {};
    stat->type = STGTY_STREAM;
    stat->cbSize.QuadPart = static_cast<ULONGLONG>(item_->size);
    stat->grfMode = STGM_READ;
    if ((flags & STATFLAG_NONAME) == 0) return ::SHStrDupW(item_->name.c_str(), &stat->pwcsName);
    return S_OK;
  }

  STDMETHODIMP Write(const void*, ULONG, ULONG*) override { return STG_E_ACCESSDENIED; }
  STDMETHODIMP SetSize(ULARGE_INTEGER) override { return STG_E_ACCESSDENIED; }
  STDMETHODIMP Commit(DWORD) override { return S_OK; }
  STDMETHODIMP Revert() override { return S_OK; }
  STDMETHODIMP LockRegion(ULARGE_INTEGER, ULARGE_INTEGER, DWORD) override {
    return STG_E_INVALIDFUNCTION;
  }
  STDMETHODIMP UnlockRegion(ULARGE_INTEGER, ULARGE_INTEGER, DWORD) override {
    return STG_E_INVALIDFUNCTION;
  }
  STDMETHODIMP Clone(IStream** out) override {
    if (out == nullptr) return STG_E_INVALIDPOINTER;
    auto* copy = new RemoteStream(item_);
    copy->position_ = position_;
    *out = copy;
    return S_OK;
  }

 private:
  virtual ~RemoteStream() {
    // Copy cancelled: no point in finishing the download.
    if (item_->requested && !item_->failed && Available(*item_) < item_->size) {
      Notify("unused", *item_);
      item_->requested = false;
      item_->gen++;
      item_->Close();
    }
  }

  HRESULT ReadAvailable(void* buffer, DWORD want, ULONG* read) {
    const int64_t end = position_ + want;
    Request("need", *item_);
    if (!WaitFor([&] { return item_->failed || Available(*item_) >= end; }) || item_->failed) {
      return STG_E_READFAULT;
    }
    OVERLAPPED at = {};
    at.Offset = static_cast<DWORD>(position_ & 0xFFFFFFFF);
    at.OffsetHigh = static_cast<DWORD>(position_ >> 32);
    DWORD got = 0;
    if (!::ReadFile(item_->file, buffer, want, &got, &at) || got != want) return STG_E_READFAULT;
    position_ += got;
    if (read != nullptr) *read = got;
    return S_OK;
  }

  std::atomic<ULONG> refs_{1};
  ItemPtr item_;
  int64_t position_ = 0;
};

CLIPFORMAT DescriptorFormat() {
  static const UINT format = ::RegisterClipboardFormatW(CFSTR_FILEDESCRIPTORW);
  return static_cast<CLIPFORMAT>(format);
}
CLIPFORMAT ContentsFormat() {
  static const UINT format = ::RegisterClipboardFormatW(CFSTR_FILECONTENTS);
  return static_cast<CLIPFORMAT>(format);
}

// What is dragged: list of the files (folders included) and content of each.
class RemoteData : public IDataObject, public IDataObjectAsyncCapability {
 public:
  explicit RemoteData(std::vector<ItemPtr> roots) : roots_(std::move(roots)) {}

  STDMETHODIMP QueryInterface(REFIID iid, void** out) override {
    if (out == nullptr) return E_POINTER;
    if (iid == IID_IUnknown || iid == IID_IDataObject) {
      *out = static_cast<IDataObject*>(this);
    } else if (iid == __uuidof(IDataObjectAsyncCapability)) {
      *out = static_cast<IDataObjectAsyncCapability*>(this);
    } else {
      *out = nullptr;
      return E_NOINTERFACE;
    }
    AddRef();
    return S_OK;
  }
  STDMETHODIMP_(ULONG) AddRef() override { return ++refs_; }
  STDMETHODIMP_(ULONG) Release() override {
    const ULONG left = --refs_;
    if (left == 0) delete this;
    return left;
  }

  STDMETHODIMP GetData(FORMATETC* format, STGMEDIUM* medium) override {
    if (format == nullptr || medium == nullptr) return E_INVALIDARG;
    *medium = {};
    const HRESULT known = QueryGetData(format);
    if (known != S_OK) return known;
    AddRef();
    const HRESULT result =
        format->cfFormat == DescriptorFormat() ? Descriptors(medium) : Contents(format->lindex, medium);
    Release();
    return result;
  }

  STDMETHODIMP QueryGetData(FORMATETC* format) override {
    if (format == nullptr) return E_INVALIDARG;
    if (format->dwAspect != DVASPECT_CONTENT) return DV_E_DVASPECT;
    if (format->cfFormat == DescriptorFormat()) {
      return (format->tymed & TYMED_HGLOBAL) != 0 ? S_OK : DV_E_TYMED;
    }
    if (format->cfFormat == ContentsFormat()) {
      return (format->tymed & TYMED_ISTREAM) != 0 ? S_OK : DV_E_TYMED;
    }
    return DV_E_FORMATETC;
  }

  STDMETHODIMP EnumFormatEtc(DWORD direction, IEnumFORMATETC** out) override {
    if (direction != DATADIR_GET) return E_NOTIMPL;
    const FORMATETC formats[] = {
        {DescriptorFormat(), nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL},
        {ContentsFormat(), nullptr, DVASPECT_CONTENT, -1, TYMED_ISTREAM}};
    return ::SHCreateStdEnumFmtEtc(2, formats, out);
  }

  STDMETHODIMP GetDataHere(FORMATETC*, STGMEDIUM*) override { return E_NOTIMPL; }
  STDMETHODIMP GetCanonicalFormatEtc(FORMATETC*, FORMATETC* out) override {
    if (out != nullptr) out->ptd = nullptr;
    return E_NOTIMPL;
  }
  STDMETHODIMP SetData(FORMATETC*, STGMEDIUM*, BOOL) override { return E_NOTIMPL; }
  STDMETHODIMP DAdvise(FORMATETC*, DWORD, IAdviseSink*, DWORD*) override {
    return OLE_E_ADVISENOTSUPPORTED;
  }
  STDMETHODIMP DUnadvise(DWORD) override { return OLE_E_ADVISENOTSUPPORTED; }
  STDMETHODIMP EnumDAdvise(IEnumSTATDATA**) override { return OLE_E_ADVISENOTSUPPORTED; }

  // Copy in the background: after the release the app can still be used.
  STDMETHODIMP SetAsyncMode(BOOL) override { return S_OK; }
  STDMETHODIMP GetAsyncMode(BOOL* async) override {
    if (async == nullptr) return E_POINTER;
    *async = TRUE;
    return S_OK;
  }
  STDMETHODIMP StartOperation(IBindCtx*) override {
    copying_ = true;
    return S_OK;
  }
  STDMETHODIMP InOperation(BOOL* in_operation) override {
    if (in_operation == nullptr) return E_POINTER;
    *in_operation = copying_ ? TRUE : FALSE;
    return S_OK;
  }
  STDMETHODIMP EndOperation(HRESULT, IBindCtx*, DWORD) override {
    copying_ = false;
    return S_OK;
  }

 private:
  struct Row {
    std::wstring path;
    ItemPtr item;
  };

  virtual ~RemoteData() = default;

  bool Collect(const ItemPtr& item, const std::wstring& path, std::vector<Row>* rows) {
    if (path.size() >= MAX_PATH) {
      ReportError("Path too long for Windows: drag a subfolder");
      return false;
    }
    rows->push_back({path, item});
    if (!item->is_dir) return true;
    if (!WaitListed(item)) {
      ReportError("Cannot read one of the dragged folders");
      return false;
    }
    for (const auto& child : item->children) {
      if (!Collect(child, path + L"\\" + child->name, rows)) return false;
    }
    return true;
  }

  HRESULT Descriptors(STGMEDIUM* medium) {
    if (!collected_) {
      std::vector<Row> rows;
      for (const auto& root : roots_) {
        if (!Collect(root, root->name, &rows)) return E_FAIL;
      }
      rows_ = std::move(rows);
      collected_ = true;
    }
    if (rows_.empty()) return E_FAIL;
    const size_t bytes =
        sizeof(FILEGROUPDESCRIPTORW) + (rows_.size() - 1) * sizeof(FILEDESCRIPTORW);
    HGLOBAL memory = ::GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, bytes);
    if (memory == nullptr) return E_OUTOFMEMORY;
    auto* group = static_cast<FILEGROUPDESCRIPTORW*>(::GlobalLock(memory));
    if (group == nullptr) {
      ::GlobalFree(memory);
      return E_OUTOFMEMORY;
    }
    group->cItems = static_cast<UINT>(rows_.size());
    for (size_t i = 0; i < rows_.size(); i++) {
      const Item& item = *rows_[i].item;
      FILEDESCRIPTORW& fd = group->fgd[i];
      fd.dwFlags = static_cast<DWORD>(FD_ATTRIBUTES | FD_WRITESTIME | FD_PROGRESSUI | FD_UNICODE);
      fd.dwFileAttributes = item.is_dir ? FILE_ATTRIBUTE_DIRECTORY : FILE_ATTRIBUTE_NORMAL;
      ULARGE_INTEGER time;  // seconds since 1970 -> tenths of a microsecond since 1601
      time.QuadPart = static_cast<ULONGLONG>(item.mtime + 11644473600LL) * 10000000ULL;
      fd.ftLastWriteTime.dwLowDateTime = time.LowPart;
      fd.ftLastWriteTime.dwHighDateTime = time.HighPart;
      if (!item.is_dir) {
        fd.dwFlags |= static_cast<DWORD>(FD_FILESIZE);
        fd.nFileSizeLow = static_cast<DWORD>(item.size & 0xFFFFFFFF);
        fd.nFileSizeHigh = static_cast<DWORD>(item.size >> 32);
      }
      std::memcpy(fd.cFileName, rows_[i].path.c_str(), (rows_[i].path.size() + 1) * sizeof(wchar_t));
    }
    ::GlobalUnlock(memory);
    medium->tymed = TYMED_HGLOBAL;
    medium->hGlobal = memory;
    return S_OK;
  }

  HRESULT Contents(LONG index, STGMEDIUM* medium) {
    if (index < 0 || static_cast<size_t>(index) >= rows_.size()) return DV_E_LINDEX;
    const ItemPtr& item = rows_[index].item;
    if (item->is_dir) return DV_E_LINDEX;
    medium->tymed = TYMED_ISTREAM;
    medium->pstm = new RemoteStream(item);
    return S_OK;
  }

  std::atomic<ULONG> refs_{1};
  std::vector<ItemPtr> roots_;
  std::vector<Row> rows_;
  bool collected_ = false;
  bool copying_ = false;
};

class DropSource : public IDropSource {
 public:
  STDMETHODIMP QueryInterface(REFIID iid, void** out) override {
    if (out == nullptr) return E_POINTER;
    if (iid == IID_IUnknown || iid == IID_IDropSource) {
      *out = static_cast<IDropSource*>(this);
      AddRef();
      return S_OK;
    }
    *out = nullptr;
    return E_NOINTERFACE;
  }
  STDMETHODIMP_(ULONG) AddRef() override { return ++refs_; }
  STDMETHODIMP_(ULONG) Release() override {
    const ULONG left = --refs_;
    if (left == 0) delete this;
    return left;
  }
  STDMETHODIMP QueryContinueDrag(BOOL escape, DWORD keys) override {
    if (escape || (keys & MK_RBUTTON) != 0) return DRAGDROP_S_CANCEL;
    return (keys & MK_LBUTTON) == 0 ? DRAGDROP_S_DROP : S_OK;
  }
  STDMETHODIMP GiveFeedback(DWORD) override { return DRAGDROP_S_USEDEFAULTCURSORS; }

 private:
  virtual ~DropSource() = default;
  std::atomic<ULONG> refs_{1};
};

void RunDrag() {
  std::vector<ItemPtr> roots = std::move(g_pending);
  g_pending.clear();
  if (!roots.empty() && (::GetAsyncKeyState(VK_LBUTTON) & 0x8000) != 0) {
    // From here on the mouse belongs to Windows: without a release Flutter would think the button
    // is still down.
    POINT point;
    ::GetCursorPos(&point);
    ::ScreenToClient(g_view, &point);
    ::SendMessage(g_view, WM_LBUTTONUP, 0, MAKELPARAM(point.x, point.y));
    auto* data = new RemoteData(std::move(roots));
    auto* source = new DropSource();
    DWORD effect = DROPEFFECT_NONE;
    ::DoDragDrop(data, source, DROPEFFECT_COPY, &effect);
    source->Release();
    data->Release();
  }
  if (g_channel) g_channel->InvokeMethod("ended", nullptr);
}

LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == kStartDrag) {
    RunDrag();
    return 0;
  }
  return ::DefWindowProc(window, message, wparam, lparam);
}

std::wstring Wide(const std::string& text) {
  const int n = ::MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                                      nullptr, 0);
  std::wstring out(static_cast<size_t>(n), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), out.data(), n);
  return out;
}

const EncodableValue& Arg(const EncodableMap& map, const char* key) {
  static const EncodableValue null;
  const auto it = map.find(EncodableValue(key));
  return it == map.end() ? null : it->second;
}

int64_t IntArg(const EncodableMap& map, const char* key) {
  const EncodableValue& value = Arg(map, key);
  if (const auto* narrow = std::get_if<int32_t>(&value)) return *narrow;
  if (const auto* wide = std::get_if<int64_t>(&value)) return *wide;
  return 0;
}

std::wstring TextArg(const EncodableMap& map, const char* key) {
  const auto* text = std::get_if<std::string>(&Arg(map, key));
  return text == nullptr ? std::wstring() : Wide(*text);
}

std::vector<ItemPtr> ItemsFrom(const EncodableValue& value) {
  std::vector<ItemPtr> out;
  const auto* list = std::get_if<EncodableList>(&value);
  if (list == nullptr) return out;
  for (const auto& entry : *list) {
    const auto* map = std::get_if<EncodableMap>(&entry);
    if (map == nullptr) continue;
    auto item = std::make_shared<Item>();
    item->id = IntArg(*map, "id");
    item->name = TextArg(*map, "name");
    item->size = IntArg(*map, "size");
    item->mtime = IntArg(*map, "mtime");
    const auto* dir = std::get_if<bool>(&Arg(*map, "dir"));
    item->is_dir = dir != nullptr && *dir;
    g_items[item->id] = item;
    out.push_back(std::move(item));
  }
  return out;
}

void OnCall(const flutter::MethodCall<EncodableValue>& call,
            std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const std::string& method = call.method_name();
  if (method == "start") {
    // DoDragDrop does not return until the release: it must be started outside this call from Dart.
    for (auto it = g_items.begin(); it != g_items.end();) {
      it = it->second.expired() ? g_items.erase(it) : std::next(it);
    }
    g_pending = call.arguments() == nullptr ? std::vector<ItemPtr>() : ItemsFrom(*call.arguments());
    const bool held = (::GetAsyncKeyState(VK_LBUTTON) & 0x8000) != 0;
    const bool started = held && ::PostMessage(g_window, kStartDrag, 0, 0) != 0;
    if (!started) g_pending.clear();
    result->Success(EncodableValue(started));
    return;
  }
  const auto* args = call.arguments() == nullptr ? nullptr : std::get_if<EncodableMap>(call.arguments());
  if (args == nullptr || (method != "local" && method != "failed" && method != "listing")) {
    result->NotImplemented();
    return;
  }
  const auto found = g_items.find(IntArg(*args, "id"));
  const ItemPtr item = found == g_items.end() ? nullptr : found->second.lock();
  if (item && item->gen == IntArg(*args, "gen")) {
    if (method == "listing") {
      item->children = ItemsFrom(Arg(*args, "items"));
      item->listed = true;
    } else if (method == "failed") {
      item->failed = true;
      item->Close();
    } else if (item->file == INVALID_HANDLE_VALUE) {
      item->file = ::CreateFileW(TextArg(*args, "path").c_str(), GENERIC_READ,
                                 FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
                                 OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
      if (item->file == INVALID_HANDLE_VALUE) item->failed = true;
    }
  }
  result->Success();
}

}  // namespace

void DragSourceRegister(flutter::FlutterEngine* engine, HWND view) {
  g_view = view;
  WNDCLASSW window_class = {};
  window_class.lpfnWndProc = WindowProc;
  window_class.hInstance = ::GetModuleHandle(nullptr);
  window_class.lpszClassName = L"HomeLhubDragSource";
  ::RegisterClassW(&window_class);
  g_window = ::CreateWindowExW(0, window_class.lpszClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE,
                               nullptr, window_class.hInstance, nullptr);
  g_channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      engine->messenger(), "it.homelhub/drag", &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler(OnCall);
}

void DragSourceShutdown() {
  if (g_channel) g_channel->SetMethodCallHandler(nullptr);
  g_channel = nullptr;
  if (g_window != nullptr) ::DestroyWindow(g_window);
  g_window = nullptr;
}
