"""
CPU usage from the idle time of each core (cpuidle).

Android denies /proc/stat to apps, but lets them read /sys/devices/system/cpu. The kernel updates the idle time
only when the core wakes up: before reading it we move onto that core, so it is always fresh.
Where cpuidle is missing an estimate remains: the Android governor raises the frequency in proportion to the load.
"""
import glob
import os
import re
import time

ROOT = "/sys/devices/system/cpu"
HEADROOM = 1.25     # the "schedutil" governor keeps the frequency 25% above what is needed


def _number(path):
    try:
        with open(path) as f:
            return int(f.read())
    except (OSError, ValueError):
        return None


class Reader:
    def __init__(self, root=ROOT):
        self.root = root
        self.cores = sorted(int(m[1]) for p in glob.glob(f"{root}/cpu[0-9]*") if (m := re.search(r"cpu(\d+)$", p)))
        self.states = {c: glob.glob(f"{root}/cpu{c}/cpuidle/state[0-9]*/time") for c in self.cores}
        self.before = {}
        self.speeds = set()     # if the frequency is fixed it says nothing about the load

    def _speed(self, core):
        """Current frequency relative to the maximum, or None."""
        d = f"{self.root}/cpu{core}/cpufreq"
        now, top = _number(f"{d}/scaling_cur_freq"), _number(f"{d}/cpuinfo_max_freq")
        return now / top if now and top else None

    def _idle(self, core):
        """(instant, idle time in us, read from the core itself) or None."""
        try:
            os.sched_setaffinity(0, {core})
            there = True
        except (OSError, AttributeError):       # core off, or denied to background apps
            there = False
        times = [_number(p) for p in self.states[core]]
        if not times or None in times:
            return None
        return time.monotonic_ns() / 1000, sum(times), there

    def read(self):
        """Usage of each core in percent since the previous reading, and whether it is an estimate. None = not readable."""
        try:
            allowed = os.sched_getaffinity(0)
        except (OSError, AttributeError):
            allowed = None
        now = {c: self._idle(c) for c in self.cores}
        if allowed:
            try:
                os.sched_setaffinity(0, allowed)
            except OSError:
                pass
        before, self.before = self.before, now
        out, estimated = [], False
        for c in self.cores:
            a, b, speed = before.get(c), now[c], self._speed(c)
            if b is None:
                if speed is not None:
                    if len(self.speeds) < 3:
                        self.speeds.add(speed)
                    if len(self.speeds) < 3:
                        continue
                    estimated = True
                    out.append(round(min(100.0, speed / HEADROOM * 100), 1))
                continue
            if a is None:
                continue
            rest = b[1] - a[1]
            if rest == 0 and not b[2] and (speed or 0) < .6:
                out.append(0.0)         # no update and a slow core: it is sleeping, not working
            else:
                out.append(round(max(0.0, min(100.0, (1 - rest / (b[0] - a[0])) * 100)), 1))
        return out or None, estimated
