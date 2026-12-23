# Aether Space

Aether Space is my home network of Raspberry Pis for music, shared media,
and label printing. This repository contains the scripts and host-specific
settings used to configure and maintain those devices.

## Contents

- [System overview](#system-overview)
- [Scripts](#scripts)
- [TODO](#todo)

## System overview

```mermaid
flowchart TD
    internet([🌐 Internet]) ===|WAN| router[Router]

    internet ===|4G/5G| iPhone["`
      **iPhone** CarPlay
      LyrPlay
        `"]
    router -.-|WireGuard| iPhone

    router ---|LAN| aether-net["`
      **AetherNet**
      Access Point
    `"]
    router -.-|Wi-Fi| office["`
      **Office**
      MacBook, iPhone, Printer, ...
    `"]
    router -.-|...| office
    router -.-|...| office

    aether-net -.-|Wi-Fi| aether-cast
    aether-net -.-|Wi-Fi| aether-pod-xxx
    aether-net -.-|...| aether-pod-xxx
    aether-net -.-|...| aether-pod-xxx
    aether-net -.-|Wi-Fi| aether-print

    subgraph WIFI ["Wi-Fi SSID: aether-net"]
        direction LR
        aether-cast["`
          **AetherCast**
          aether-cast.fritz.box
        `"]
        aether-cast ---|USB| aether-cast-harddrive[Hard drive]

        aether-pod-xxx["`
          **AetherPod...**
          aether-pod-...fritz.box
        `"]
        aether-pod-xxx ---|USB| aether-pod-xxx-speaker["`
          Audio Interface
          Speaker
        `"]

        aether-print["`
          **AetherPrint**
          aether-print.fritz.box
        `"]
        aether-print ---|USB| aether-print-printer[Printer]

    end
```

- **AetherCast** serves the music library with Lyrion Music Server, Material
  Skin, and ShairTunes2W, and shares its media directories over SMB.
- **AetherPod...** devices play audio through Squeezelite.
- **AetherPrint** shares a USB-connected DYMO LabelWriter 450.

## Scripts

Run the host selection and control scripts on the Mac. Run `setup.sh` and the
disk/certificate maintenance scripts on the target Pi, unless noted.

| Script | Purpose |
| --- | --- |
| `scripts/select-host.sh` | Discover and interactively select a Pi using reverse DNS. |
| `scripts/control-host.sh` | Copy the setup files to a Pi and run setup over SSH. |
| `scripts/setup.sh` | Update and configure a Pi according to its config files. |
| `scripts/prepare-media-disk.sh` | Explicitly initialize a USB disk as GPT/ext4. |
| `scripts/trust-cups-cert.sh` | Verify a CUPS certificate over SSH and optionally trust it on macOS. |
| `scripts/replace-cups-cert.sh` | Replace or manage the CUPS certificate on the Pi. |

Start with:

```bash
./scripts/control-host.sh --help
./scripts/control-host.sh
```

All scripts provide `--help` where supported. For operating procedures and
safety notes, see [OPERATIONS.md](./OPERATIONS.md). For setup options and
host-specific settings, see [CONFIG.md](./CONFIG.md).

## TODO

- Configure serial console access for recovery.
