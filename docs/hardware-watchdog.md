# Hardware watchdog auto-reboot

Linux hosts with a hardware watchdog device (`/dev/watchdog`) can automatically
reboot if the kernel or userspace hangs and stops pinging the timer. By default,
NixOS leaves `RuntimeWatchdogSec` disabled (`0`), so a hard lockup stays wedged
until someone power-cycles the machine.

## When to enable it

Consider enabling the runtime watchdog on unattended NixOS hosts (such as
`pannu`) if a silent hard freeze recurs and manual power-cycling is undesirable.

Before enabling it, note the trade-off: an automatic reboot restores
availability, but a hard reset does not flush in-memory logs. Pair it with
`efi_pstore` (already loaded on EFI systems) or remote log shipping if you need
post-mortem diagnostics from crashes.

## NixOS configuration

Add this to the machine's configuration (for example, `machines/pannu.nix`):

```nix
systemd.settings.Manager = {
  RuntimeWatchdogSec = "30s";
  RebootWatchdogSec = "10min";
};
```

- `RuntimeWatchdogSec` sets the timeout after which the hardware watchdog resets
  the machine if systemd stops petting `/dev/watchdog` (systemd pings it at half
  the configured interval).
- `RebootWatchdogSec` bounds the second phase of reboot or shutdown (after
  regular services have stopped) before the watchdog forces a reset (systemd's
  default is `10min`). It does not cap a stuck service while PID 1 is still
  responsive; bounding the first phase requires `JobTimeoutSec` and
  `JobTimeoutAction` on `shutdown.target`.
- On AMD systems, the `sp5100_tco` driver provides `/dev/watchdog0`. Verify that
  the driver is loaded and that `/dev/watchdog` exists before deploying.

## Verification

Check that the watchdog device exists and that systemd armed the runtime timer:

```sh
ls -l /dev/watchdog* && systemctl show --property=RuntimeWatchdogUSec,RebootWatchdogUSec
```

`RuntimeWatchdogUSec` should report the configured interval instead of `0`.

After an unexpected reset, check the previous boot's journal, pstore, and
hardware reset reason:

```sh
journalctl -b -1 -n 50 --no-pager && journalctl -b 0 -k --no-pager | grep -iE 'watchdog|reset reason|pstore'
```
