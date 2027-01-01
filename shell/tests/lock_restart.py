"""Start the shell in a session that is already locked; see harness.py."""

from harness import check, finish, js, names, wait

check(js("lock.locked") is True and "lock" in names(), "a restarted shell covers the screen at once")
check(wait(lambda: js("lock.state.phase") == "locked"), "and takes over the lock")
finish()
