"""One build of a directory at a time, between processes and threads.

sim/run.py runs the tests in parallel, and many build the same things where
they are kept (build/<board>/, emu/build/...): two at once remove and read each
other's files, and may even link a wrong image without an error.

  @one_at_a_time(lambda board, d=None: d or default)     a build function: the
  def build(board, d=None): ...                          directory it writes

The second one waits and then finds it up to date (or builds it again, alone).
The lock is the operating system's, on build.lock in the directory: it goes
with its process, whatever ends it, and the file stays. The functions may call
each other as long as each has a directory of its own (it is not reentrant).
"""
import contextlib
import functools
import os
import time

if os.name == "nt":
    import msvcrt

    def _try(f):
        f.seek(0)
        msvcrt.locking(f.fileno(), msvcrt.LK_NBLCK, 1)

    def _free(f):
        f.seek(0)
        msvcrt.locking(f.fileno(), msvcrt.LK_UNLCK, 1)
else:
    import fcntl

    def _try(f):
        fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)

    def _free(f):
        fcntl.flock(f, fcntl.LOCK_UN)

TIMEOUT = 1800                          # seconds (picolibc from nothing: a minute)


@contextlib.contextmanager
def lock(d):
    os.makedirs(d, exist_ok=True)
    path = os.path.join(d, "build.lock")
    with open(path, "a+b") as f:
        end = time.monotonic() + TIMEOUT
        while True:
            try:
                _try(f)
                break
            except OSError:
                if time.monotonic() > end:
                    raise TimeoutError(f"{path}: another process has been building for "
                                       f"{TIMEOUT // 60} minutes")
                time.sleep(0.05)
        try:
            yield
        finally:
            _free(f)


def one_at_a_time(where):
    """where(the function's arguments) -> the directory it builds."""
    def deco(build):
        @functools.wraps(build)
        def one(*args, **kw):
            with lock(where(*args, **kw)):
                return build(*args, **kw)
        return one
    return deco
