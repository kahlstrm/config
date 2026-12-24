# Framework laptop

Nix store space management and Bluetooth power management on `frame-work`.

## Decisions

- **Disable USB runtime autosuspend for Bluetooth.** The [MT7925 can stop responding after autosuspend](https://bugzilla.redhat.com/show_bug.cgi?id=2372880). Disabling it for the `btusb` driver may increase idle power use for Bluetooth adapters. System suspend and Wi-Fi power settings stay unchanged.

- **Collect unused store paths during builds.** Large builds can fill the disk between weekly collections. Below 20 GiB free, Nix tries to recover enough space to reach 60 GiB. The gap leaves room for more builds before another collection. Live paths remain protected, so the target is not guaranteed.
