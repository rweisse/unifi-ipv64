# UniFI-IPv64

Home Assistant app that keeps the DynDNS records of an
[ipv64.net](https://ipv64.net) domain in sync with the public IPv4 and IPv6
address of a UniFi router.

[![Open your Home Assistant instance and show the app repository dialog with a specific repository URL pre-filled.](https://my.home-assistant.io/badges/supervisor_add_addon_repository.svg)](https://my.home-assistant.io/redirect/supervisor_add_addon_repository/?repository_url=https%3A%2F%2Fgithub.com%2Frweisse%2Funifi-ipv64)

## Features

- Reads the public IPv4 and IPv6 address directly from the UniFi router API.
- Updates ipv64.net only when an address has changed.
- The ipv64.net update key selects the domain (no subdomain needed).
- Caches the last synchronized addresses across restarts.
- Separate switches for IPv4 and IPv6 updates.
- Configurable check interval in minutes.

## Installation

Add this repository to your Home Assistant app store:

```text
https://github.com/rweisse/unifi-ipv64
```

Or copy the `unifi_ipv64` folder into the `local_apps` folder of your Home
Assistant installation.

## Configuration

| Option | Description |
| --- | --- |
| `UNIFI_HOSTNAME` | Hostname or IP address of the UniFi router. |
| `UNIFI_KEY` | API key of the UniFi router. |
| `IPv64_KEY` | Update key of the ipv64.net domain (the key determines the domain). |
| `IPv4_ENABLED` | Enable IPv4 updates. |
| `IPv6_ENABLED` | Enable IPv6 updates. |
| `INTERVAL` | Minutes between two checks. |
| `UNIFI_VERIFY_SSL` | Verify the router's TLS certificate (off by default). |
| `log_level` | App log level. |

See [unifi_ipv64/DOCS.md](unifi_ipv64/DOCS.md) for the full documentation,
including how the update logic works and troubleshooting hints.

## Disclaimer

This project is an independent, unofficial third-party app. It is not
affiliated with, endorsed by, or supported by Ubiquiti Inc. or by ipv64.net
(Prox IT UG (haftungsbeschränkt)).

"UniFi", "Ubiquiti", "ipv64" and related names are trademarks or service
marks of their respective owners. They are used here only to describe
compatibility, and their use does not imply any endorsement.
