#ifndef RUNNER_DRAG_SOURCE_H_
#define RUNNER_DRAG_SOURCE_H_

#include <flutter/flutter_engine.h>
#include <windows.h>

// Dragging remote files to File Explorer (channel "it.homelhub/drag"). They are "virtual"
// files: the data is downloaded only when the destination reads it. Needs OleInitialize.
void DragSourceRegister(flutter::FlutterEngine* engine, HWND view);

// To call before destroying the engine: releases the pending reads.
void DragSourceShutdown();

#endif  // RUNNER_DRAG_SOURCE_H_
