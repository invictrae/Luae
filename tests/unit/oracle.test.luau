local lib = require("../oracle/lib")

assert(lib.versionAtLeast("4.4.4", "3.25"), "a newer cmake is accepted")
assert(lib.versionAtLeast("3.25", "3.25"), "the exact minimum is accepted")
assert(not lib.versionAtLeast("3.24.9", "3.25"), "an older cmake is rejected")
assert(not lib.versionAtLeast("garbage", "3.25"), "an unreadable version is rejected")
