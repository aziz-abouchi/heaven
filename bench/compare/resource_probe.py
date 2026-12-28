#!/usr/bin/env python3
"""Best-effort Linux process-tree, host-network and thermal sampling."""
import os
import threading
from pathlib import Path

def _proc_tree(pid):
    pending, seen = [pid], set()
    ticks = rss = threads = read_bytes = write_bytes = 0
    while pending:
        current = pending.pop()
        if current in seen: continue
        seen.add(current)
        base = Path('/proc') / str(current)
        try:
            raw = (base / 'stat').read_text()
            fields = raw[raw.rfind(')') + 2:].split()
            ticks += int(fields[11]) + int(fields[12])
            threads += int(fields[17])
            rss += int(fields[21]) * os.sysconf('SC_PAGE_SIZE')
            pending.extend(int(x) for x in (base / 'task' / str(current) / 'children').read_text().split())
        except (OSError, ValueError, IndexError): continue
        try:
            values = dict((k.strip(), int(v.strip())) for k, v in
                          (line.split(':', 1) for line in (base / 'io').read_text().splitlines()))
            read_bytes += values.get('read_bytes', 0)
            write_bytes += values.get('write_bytes', 0)
        except (OSError, ValueError): pass
    return (ticks / os.sysconf('SC_CLK_TCK'), rss // 1024, threads, read_bytes, write_bytes)

def _network():
    try:
        rx = tx = 0
        for line in Path('/proc/net/dev').read_text().splitlines()[2:]:
            if ':' not in line: continue
            _, raw = line.split(':', 1)
            f = raw.split()
            if len(f) >= 9: rx += int(f[0]); tx += int(f[8])
        return (rx, tx)
    except (OSError, ValueError, IndexError): return None

def _thermal():
    values = []
    for path in Path('/sys/class/thermal').glob('thermal_zone*/temp'):
        try: values.append(int(path.read_text().strip()))
        except (OSError, ValueError): pass
    return max(values) if values else None

class ResourceSampler:
    def __init__(self, pid, interval_ms=25):
        self.pid, self.interval = pid, interval_ms / 1000
        self.stop_event = threading.Event()
        self.samples = 0
        self.peak_threads = self.peak_rss_kib = self.peak_thermal_millic = None
        self.first = self.last = None
        self.net_first = self.net_last = None
        self.thermal_first = self.thermal_last = None
        self.thread = None
    def _sample(self):
        try:
            p = _proc_tree(self.pid)
            self.first = p if self.first is None else self.first
            self.last = p
            self.peak_rss_kib = max(self.peak_rss_kib or 0, p[1])
            self.peak_threads = max(self.peak_threads or 0, p[2])
        except (OSError, ValueError): pass
        n = _network()
        if n is not None:
            self.net_first = n if self.net_first is None else self.net_first
            self.net_last = n
        t = _thermal()
        if t is not None:
            self.thermal_first = t if self.thermal_first is None else self.thermal_first
            self.thermal_last = t
            self.peak_thermal_millic = max(self.peak_thermal_millic or t, t)
        self.samples += 1
    def _loop(self):
        while not self.stop_event.is_set():
            self._sample()
            self.stop_event.wait(self.interval)
        self._sample()
    def start(self):
        if not Path('/proc').exists(): return
        self.thread = threading.Thread(target=self._loop, daemon=True)
        self.thread.start()
    def stop(self):
        if self.thread is not None:
            self.stop_event.set()
            self.thread.join()
        d = lambda i: self.last[i] - self.first[i] if self.first and self.last and self.last[i] >= self.first[i] else None
        nd = lambda i: self.net_last[i] - self.net_first[i] if self.net_first and self.net_last and self.net_last[i] >= self.net_first[i] else None
        return {
            'resource_sample_count': self.samples,
            'resource_sample_interval_ms': self.interval * 1000,
            'peak_threads_sampled': self.peak_threads,
            'process_tree_rss_peak_sampled_kib': self.peak_rss_kib,
            'process_tree_io_read_bytes': d(3), 'process_tree_io_write_bytes': d(4),
            'host_network_rx_bytes_delta': nd(0), 'host_network_tx_bytes_delta': nd(1),
            'host_network_scope': 'system-wide, includes unrelated traffic',
            'thermal_start_millic': self.thermal_first, 'thermal_end_millic': self.thermal_last,
            'thermal_peak_millic': self.peak_thermal_millic,
            'thermal_scope': 'maximum readable thermal-zone sensor, not process heat attribution',
            'process_tree_cpu_sampled_seconds': d(0),
        }
