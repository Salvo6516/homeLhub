"""
Uso della CPU dal tempo di riposo di ogni core (cpuidle).

Android nega /proc/stat alle app, ma lascia leggere /sys/devices/system/cpu. Il kernel aggiorna il tempo di
riposo solo quando il core si sveglia: prima di leggerlo ci si sposta su quel core, cosi' e' sempre fresco.
Dove cpuidle manca resta una stima: il regolatore di Android alza la frequenza in proporzione al carico.
"""
import glob
import os
import re
import time

ROOT = "/sys/devices/system/cpu"
HEADROOM = 1.25     # il regolatore "schedutil" tiene la frequenza del 25% sopra il necessario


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
        self.speeds = set()     # se la frequenza e' fissa non dice nulla del carico

    def _speed(self, core):
        """Frequenza attuale in rapporto alla massima, o None."""
        d = f"{self.root}/cpu{core}/cpufreq"
        now, top = _number(f"{d}/scaling_cur_freq"), _number(f"{d}/cpuinfo_max_freq")
        return now / top if now and top else None

    def _idle(self, core):
        """(istante, tempo di riposo in us, letto dal core stesso) o None."""
        try:
            os.sched_setaffinity(0, {core})
            there = True
        except (OSError, AttributeError):       # core spento, o vietato alle app in secondo piano
            there = False
        times = [_number(p) for p in self.states[core]]
        if not times or None in times:
            return None
        return time.monotonic_ns() / 1000, sum(times), there

    def read(self):
        """Uso di ogni core in percento dalla lettura precedente, e se e' una stima. None = non leggibile."""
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
                out.append(0.0)         # nessun aggiornamento e core lento: sta dormendo, non lavorando
            else:
                out.append(round(max(0.0, min(100.0, (1 - rest / (b[0] - a[0])) * 100)), 1))
        return out or None, estimated
