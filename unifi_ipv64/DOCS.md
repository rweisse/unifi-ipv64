# UniFI-IPv64

Keeps the DynDNS records of your [ipv64.net](https://ipv64.net) domain in sync
with the public IPv4 and IPv6 address of a UniFi router.

The app reads the current public addresses directly from the UniFi router over
its local API and only calls the ipv64.net update API when an address has
actually changed.

## Installation

### As an app repository

1. In Home Assistant go to **Settings** > **Apps** > **Install app**.
2. Open the menu in the top right corner and select **Repositories**.
3. Add `https://github.com/rweisse/unifi-ipv64` and select **Add**.
4. Find **UniFI-IPv64** in the app store and select **Install**.
5. Open the **Configuration** tab, fill in the options and start the app.

### Copy it to `local_apps`

Copy the `unifi_ipv64` folder into the `local_apps` folder of your Home
Assistant installation (for example through the Samba share or the Terminal &
SSH app). The app then shows up in the app store under **Local apps**.

## Configuration

| Option | Required | Default | Description |
| --- | --- | --- | --- |
| `UNIFI_HOSTNAME` | yes | – | Hostname or IP address of the UniFi router, optionally with a port, for example `192.168.1.1` or `192.168.1.1:443`. A leading `http://` or `https://` is removed automatically. |
| `UNIFI_KEY` | yes | – | API key of the UniFi router. Create it in the UniFi OS console under **Settings** > **Control Plane** > **Integrations**. |
| `IPv64_KEY` | yes | – | Update key (domain or record token) of the ipv64.net domain, found in the ipv64.net dashboard. The key determines the domain, so no domain name is configured. |
| `IPv4_ENABLED` | yes | `true` | Update the IPv4 address (A record). |
| `IPv6_ENABLED` | yes | `true` | Update the IPv6 address (AAAA record). |
| `INTERVAL` | yes | `5` | Minutes between two checks, from 1 to 1440. |
| `UNIFI_VERIFY_SSL` | yes | `false` | Verify the TLS certificate of the router. Leave it off for the self-signed certificate most UniFi routers use. |
| `log_level` | yes | `info` | Detail level of the app log. Set it to `debug` when troubleshooting. |

At least one of `IPv4_ENABLED` and `IPv6_ENABLED` must be enabled. If both are
off, the app stops with a clear error message.

## How it works

Every `INTERVAL` minutes the app calls the local UniFi API:

```text
https://<UNIFI_HOSTNAME>/proxy/network/v2/api/site/default/aggregated-dashboard?historySeconds=0
```

The public addresses are taken from the `WAN` entry of the WAN groups of the
response. The app then compares them with the addresses of the previous run:

- Both addresses unchanged: nothing is sent to ipv64.net.
- At least one address changed: the matching update URL is called.

The update variant depends on the enabled address families:

| Enabled | Request |
| --- | --- |
| IPv4 and IPv6 | `https://ipv64.net/nic/update?key=[IPv64_KEY]&ip=[IPv4]&ip6=[IPv6]` |
| IPv4 only | `https://ipv64.net/nic/update?key=[IPv64_KEY]&ip=[IPv4]` |
| IPv6 only | `https://ipv64.net/nic/update?key=[IPv64_KEY]&ip6=[IPv6]` |

The `domain` parameter is intentionally not sent: the ipv64.net update key
already belongs to exactly one domain (domain key) or one record (record
token), and ipv64.net updates that target automatically.

The addresses of the last successful update are stored in `/data/state.json`
inside the app. They are loaded again after a restart, so the app knows the
last synchronized state even after Home Assistant reboots. If an update fails,
the stored addresses are left untouched and the app retries on the next run.

On the very first start the cache is empty, so both enabled addresses are sent
to ipv64.net once.

### Notes

- The ipv64.net update key must be a domain key or a record token. An account
  update token cannot be used, because it requires the `domain` parameter,
  which this app does not send.
- The UniFi API is queried with the site name `default`. If your UniFi console
  uses a different site name, the request returns no WAN information.
- The ipv64.net update API allows at most 3 requests within 10 seconds and has
  a daily limit that depends on your account class. Because the app only sends
  a request when an address changed, the limits are normally not an issue.
- Addresses reported with a prefix length (for example `/64`) are normalized
  before they are sent.
- If an enabled address family is not reported by the router (for example no
  IPv6 from the provider), the app logs a warning and updates only the family
  that is available.

## Troubleshooting

### The app stops with "Both IPv4_ENABLED and IPv6_ENABLED are disabled"

Enable at least one of the two switches in the app configuration.

### "Unable to query the UniFi router"

- Check `UNIFI_HOSTNAME` and that the router is reachable from Home Assistant.
- Verify the API key in the UniFi console. A wrong key returns HTTP 401.
- Check whether the router uses a different port than 443.
- If the router has a trusted certificate, enable `UNIFI_VERIFY_SSL`.

### "The UniFi router returned an unexpected response"

- The router answered, but not with the expected dashboard data. Usually the
  site name is not `default`, or the API key does not have the required rights.
- Set `log_level` to `debug` to see the requested URL.

### ipv64.net update fails

- The app log shows the HTTP status and the answer of ipv64.net, for example
  `{"info":"nohost","status":"404 Not Found"}`.
- `badauth` / HTTP 401: the update key is wrong, incomplete (32 characters,
  case-sensitive) or the account/domain is deactivated.
- `nohost` / HTTP 404: the key does not belong to a domain or record, for
  example because it is an account update token or a key from another account.
  Use the domain key shown in the ipv64.net dashboard.
- `abuse` / HTTP 429: you hit a rate limit (at most 3 requests in 10 seconds,
  plus the daily account limit).
- If no usable IP address is reported by the router, the app updates only the
  address family that is available and logs a warning.
