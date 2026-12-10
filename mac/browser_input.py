"""Single, host-authorized browser audio source with bounded backpressure."""
from collections import deque
import secrets
import threading


class Recording:
    def __init__(self, channels, sample_rate=48000):
        if not (8000 <= sample_rate <= 192000):
            raise ValueError("不支持的浏览器音频采样率")
        self.id = secrets.token_urlsafe(18)
        self.channels = channels
        self.sample_rate = sample_rate
        self.seq = 0
        self.blocks = deque()
        self.changed = threading.Condition()
        self.closed = False

    def append(self, seq, data):
        with self.changed:
            if self.closed or seq != self.seq:
                raise ValueError("收音顺序中断，请重新开始")
            if len(self.blocks) >= 20:
                raise ValueError("主机处理速度不足，请重新开始")
            self.seq += 1
            self.blocks.append(data)
            self.changed.notify()

    def read(self, unused_size):
        with self.changed:
            self.changed.wait_for(lambda: self.blocks or self.closed, timeout=7)
            if self.blocks:
                return self.blocks.popleft()
            self.closed = True
            return b""

    def close(self):
        with self.changed:
            self.closed = True
            self.changed.notify_all()


class BrowserInput:
    def __init__(self, channels):
        self.channels = channels
        self.token = secrets.token_urlsafe(24)
        self.changed = threading.Condition()
        self.current = None

    def start(self, sample_rate=48000):
        with self.changed:
            if self.current is not None:
                raise ValueError("主机已有音频输入，请稍后再试")
            self.current = Recording(self.channels, sample_rate=sample_rate)
            self.changed.notify()
            return self.current

    def wait(self):
        with self.changed:
            self.changed.wait_for(lambda: self.current is not None)
            return self.current

    def release(self, recording):
        with self.changed:
            recording.close()
            if self.current is recording:
                self.current = None
