# Network cases

How the network cases' harness runs its test process and the programs it starts, and what a run leaves in the host's temporary directory.

### decision network-test-process-blocks-sigchld
The network cases' test process blocks SIGCHLD in every thread, and every child it starts gets the signal mask the test process started with.
- rejected: the owner proposed retrying a socket read that fails with EINTR; the owner rejected it, because a retry on failure covers the failure up instead of removing its cause.

### decision network-cases-leave-no-temporary-files
The network cases run under a private TMPDIR that must be empty when the run ends; before removing it the run stops only processes known to be its own, and the next run removes a dead run's root.
