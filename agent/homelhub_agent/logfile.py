"""The log next to the configuration, for whoever starts the agent without a terminal. The app shows it."""
import os
import sys
import time

MAX = 200_000


class Log:
    def __init__(self, path):
        self.path = path
        self.file = open(path, "a", encoding="utf-8", errors="replace")

    def write(self, text):
        if self.file.tell() > MAX:
            self.file.close()
            try:
                os.replace(self.path, f"{self.path}.1")
            except OSError:
                pass        # on Windows, if someone is reading it: start over
            self.file = open(self.path, "w", encoding="utf-8", errors="replace")
        self.file.write(text)
        self.file.flush()
        return len(text)

    def flush(self):
        self.file.flush()


def redirect(folder):
    os.makedirs(folder, exist_ok=True)
    sys.stdout = sys.stderr = Log(os.path.join(folder, "agent.log"))
    print(f"--- {time.strftime('%Y-%m-%d %H:%M:%S')}")
