# Bob

Bob is a NixOS server on ZFS. Each workload has a module in
[`services/`](./services/); Docker and Docker Compose are not part of the
runtime model.

## Services

| Workload | Persistent state |
|---|---|
| Paperless-ngx | `/var/lib/paperless` and `/var/lib/postgresql/paperless` |
| Matrix Synapse | `/var/lib/matrix-synapse` and the `matrix-synapse` database in `/var/lib/postgresql/paperless` |
| Tandoor Recipes | `/var/lib/tandoor-recipes` and the `tandoor_recipes` database in `/var/lib/postgresql/paperless` |
| OmniGraph | `/var/lib/omnigraph/cluster` |
| Proton Mail Bridge | `/var/lib/protonmail-bridge` |
| UniFi Network Application | `/var/lib/unifi` |
| Nginx | `/var/www` and ACME state under `/var/lib/acme` |
| Jackett | `/var/lib/jackett` |
| Sonarr | `/var/lib/sonarr` |
| Bazarr | `/var/lib/bazarr` and subtitles alongside media on `/nfs/Plex` |
| rTorrent and ruTorrent | `/var/lib/{rtorrent,rutorrent}` and `/nfs/Torrents` |
| Plex | `/var/lib/plexmediaserver` and `/nfs/Plex` |
| Jellyfin | `/var/lib/jellyfin` and `/nfs/Plex` |
| Attic Nix cache | `/var/lib/atticd` and Basket at `/nfs/NixCache` |
| pwppp Minecraft server | `/var/lib/minecraft/pwppp` |
| gigglesomething Minecraft server | `/var/lib/minecraft/gigglesomething` |
| wabba weewa Minecraft server | `/var/lib/minecraft/wabba-weewa` |
| Minecraft routers and Playit | Stateless; configuration is in this repository |
| Murmur, Postfix, NFS, Tailscale, ZeroTier | Their standard NixOS state paths |

Runtime credentials for Attic, Bazarr, Paperless, Tandoor, OmniGraph, Cloudflare
Tunnel, Minecraft RCON and backups, Playit, Murmur, and ruTorrent are encrypted
with SOPS in [`secrets/`](./secrets/) and materialized under `/run/secrets`. Do
not recreate plaintext copies under `/home` or `/var/lib`.

Paperless connects to the native Proton Mail Bridge on loopback port `1143`
using STARTTLS. The Bridge certificate is trusted through
`/var/lib/paperless/proton-bridge-ca.pem`. Its scheduler and task queue order
themselves after the Bridge, so mail fetching does not depend on a container
hostname.

Grafana sends alerts through that same Bridge on `127.0.0.1:1025` with
mandatory STARTTLS. Grafana reads the Bridge certificate as a systemd
credential from `services/proton-bridge-ca.pem`. The Bridge login and the
alert recipient are in `secrets/grafana-smtp.sops`. If the Bridge resets its
generated credentials or certificate, update the encrypted login or the pinned
public certificate accordingly. Use Grafana's **Bob email** contact point to
test delivery after a change.

`services/grafana-alert-rules.nix` defines the email rules and their hold
times. The thresholds cover reachability, service and collector health,
storage and backups, node resource pressure, Minecraft tick time, and GPU
temperature. When a Restic job succeeds, its unit records the time under
`/var/lib/node-exporter/textfile-collector`. The first run gets a full
backup freshness window from the time monitoring is enabled. Grafana can
report a Mimir outage while Bob and the Bridge are available.

UniFi is the native NixOS service. Import controller state from a UniFi `.unf`
backup through the setup UI at `https://bob.4amlunch.net:8443`; do not copy an
old MongoDB data directory into `/var/lib/unifi`.

## Migration history

Bob was migrated from Ubuntu and Docker Compose to this declarative NixOS
configuration. The migration backup intentionally omitted the old Sonarr and
rTorrent configuration and session state, so those histories and settings
cannot be restored. Shows and downloaded payloads remain on Basket and were
not lost. Old GeoIP databases are non-authoritative leftovers with no active
consumer.

The retired migration backup used `/nfs/Brian`; current backups use the Restic
services and `/nfs/Restic` described below.

## Network policy

Bob has an internal network at `10.42.0.2` and a management network at
`10.42.11.2`. The management interface exposes only the UniFi device plane:
TCP `8080` and UDP `1900`, `3478`, `5514`, and `10001`. Administration and all
other application traffic use internal, Tailscale, or ZeroTier.

Nginx serves Bob, Paperless, Tandoor, OmniGraph, Jackett, Jellyfin, Sonarr,
Bazarr, and ruTorrent with the wildcard ACME certificate. It also serves the
Minecraft server list and client packs at `https://minecraft.4amlunch.net`.
Unknown HTTP hosts receive `444` and unknown TLS handshakes are rejected. The
rTorrent XML-RPC listener is only reachable through its Unix socket and the
loopback nginx endpoint.

Attic listens only on loopback and Nginx exposes it internally at
`https://cache.4amlunch.net`. Pulls are public on the trusted networks; pushes
use a shared cache-scoped Attic token. The hostname is managed only in
OPNsense and is deliberately absent from public DNS and Cloudflare Tunnel.

Jellyfin is available at `https://jellyfin.4amlunch.net` on the private
networks. Clients on `10.42.0.0/24` can discover it automatically; clients on
other networks must enter that URL manually. Complete its first-run wizard
there and add `/nfs/Plex` as the media library. Then set Dashboard > Networking
> Known Proxies to `127.0.0.1`. Intel VA-API handles supported transcoding
through `/dev/dri/renderD128`; Jellyfin state is included in the hourly `/var`
backup.

Bazarr is available at `https://bazarr.4amlunch.net` on the private networks.
Sign in as `bazarr` with the password in `secrets/bazarr.sops`. From the
repository root on Deepthought, retrieve it with the following command.

```sh
sops decrypt --extract '["password"]' systems/bob/secrets/bazarr.sops
```

In Bazarr, connect to Sonarr at `127.0.0.1:8989` using the API key from Sonarr's
**Settings → General**. Both services use `/nfs/Plex`, so leave path mappings
empty. Configure subtitle providers and language profiles in Bazarr. Its state
is included in the hourly `/var` backup.

OmniGraph serves `projects` for work under `~/projects`, catch-all `misc`,
company-specific `gevulot`, Nix-specific `nix`, explicitly cross-scope
`shared`, and retained legacy `dev` graphs. The
hostname is private: Nginx proxies it to the loopback-only service, internal
DNS points it at Bob, and it is absent from Cloudflare Tunnel and public DNS.
Home Manager installs the CLI, its operator configuration, and a user-scoped
Codex skill on Deepthought and Wintermute. Wintermute's OmniGraph credential is
deployed by the Home Manager SOPS module to `~/.omnigraph/credentials`; maintain
it in `home/wintermute/secrets/omnigraph-credentials.sops`, never as plaintext
Nix configuration. Its age identity is the mode-0600 file at
`~/Library/Application Support/sops/age/keys.txt` and must be bootstrapped once
outside Nix. Deepthought's credential remains local state created with
`omnigraph login bob`. Use the HTTPS API for normal reads and writes, since
direct storage writers must not run while the server is active.

The Packwiz source uses Modrinth for Create: Oxidized and Create: Design n'
Decor so Bob can fetch them reproducibly. The generated CurseForge client ZIP
substitutes the matching CurseForge file IDs because CurseForge exports omit
Modrinth entries. Update both sets of pinned metadata when changing either mod.

Tandoor is available at `https://recipes.4amlunch.net`. It uses local accounts
with public signup disabled; create the initial administrator on Bob with:

```sh
sudo sh -c 'set -a; . /run/secrets/tandoor-environment; exec /var/lib/tandoor-recipes/tandoor-recipes-manage createsuperuser'
```

Until that administrator exists, the one-time `/setup/` wizard is reachable
only from the internal and Tailscale networks.

Share invitation links manually. Tandoor has no SMTP configuration, so an
administrator must also handle password resets.

`cloudflare-tunnel-sync.service` declaratively manages the remotely managed
Cloudflare Tunnel, Spectrum app, and public DNS records. It publishes
Paperless, Tandoor, Matrix, the root-domain Matrix discovery endpoints, and the Minecraft download page through
`https://localhost:443`, using each public hostname for the TLS and HTTP host
names. TLS verification remains enabled.

Element Web is available at `https://element.4amlunch.net` and is configured to
connect to Matrix Synapse at `https://matrix.4amlunch.net`. Matrix Synapse is
available at `https://matrix.4amlunch.net`; user IDs use the
`4amlunch.net` domain (for example, `@alice:4amlunch.net`). Federation and
client discovery use the root domain's `/.well-known/matrix/` endpoints, served
by Bob through the same tunnel. Public registration is disabled. Create users
administratively on Bob with `sudo matrix-synapse-register_new_matrix_user`;
add `-a` when creating an administrator. Synapse state and its PostgreSQL
database are included in Bob's hourly service snapshots.

`mc-router` accepts Minecraft TCP traffic on internal port `25565` and routes
`pwppp.4amlunch.net` to the isolated NeoForge listener at
`127.0.0.11:25566`, `gigglesomething.4amlunch.net` to `127.0.0.12:25567`, and
`wabba-weewa.4amlunch.net` to `127.0.0.13:25568`.
[wabba weewa](./minecraft/wabba-weewa.md) uses the supplied Minecraft 1.20.1 /
Forge 47.4.28 pack and seed `6086272851766572427`.

PWPPP is based on the active mods and configs from Deepthought's
`pwppp+` Prism Launcher instance, with the versioned changes below. It uses
Minecraft 1.21.1 and NeoForge 21.1.262.
Its configs take precedence over the previous pack, and its `my_stations`
datapack is included. Prometheus Exporter remains server-only for monitoring;
disabled mods, config backups, local player caches, credentials, and Chunky
tasks are excluded. Server address, whitelist, RCON, and voice routing remain
managed here. Player keybindings remain local to each client.

PWPPP 1.1.16 adds the selected Create addons, animals, decorations, and structure
mods from Create: Life in Motion 0.1, with their required libraries; Aeronautics
is excluded. TFMG uses Community Edition 1.2.3a, as recommended by Bits 'n' Bobs;
Bits 'n' Bobs 2.3.5 rejects upstream TFMG through 1.2.2. Vanilla Backport was
already present, so the addition is its Farmer's Delight compatibility addon.
Existing PWPPP configs are retained;
only configs for new mods are imported. AmbientSounds, CreativeCore, and
New Fog Backport are client-only. Critters and Companions needs YACL on both sides. The latter is extracted from the pinned
official Life in Motion archive, verified against its JAR hash, bundled in the
client ZIP, and served beside it for Packwiz clients.

PWPPP 1.1.17 upgrades Infinite Railways to 0.3.1 and retains the two-block
track-side clearance under its renamed `sideClearance` setting. Upstream
[0.3 migration notes](https://www.curseforge.com/minecraft/mc-mods/create-infinite-railways/files/9732904)
warn that saved 0.2 network plans are reset; built track remains.

PWPPP 1.1.18 adds Colorwheel, C2ME, Construction Wands Revived, Controlling,
Crafting Tweaks, EMF, ETF, ImmediatelyFast, Immersive Paintings Blocks, Lithium,
and Structory from Life in Motion 0.1, plus Balm and Searchables. Colorwheel,
Controlling, EMF, ETF, ImmediatelyFast, and Searchables are client-only. Existing
mod pins and configs are retained; only configs for the new mods are imported.
Lithium's raycast optimization is disabled to preserve Pantographs and Wires'
targeting of large and diagonal block hitboxes. C2ME is an alpha release; keep
the saved-world snapshot for rollback.

PWPPP 1.1.19 removes Still Life and matches Life in Motion 0.1's Streams
Reflowing 2.17.5, Vanilla Backport 1.2.2, required Platform 1.4.2, and NeoForge
21.1.262. The upgraded mods use Life's matching config settings. Lithosphere
remains at 1.8.2, and PWPPP's extra biome and structure mods remain, so terrain
will still differ from Life in Motion. Existing Still Life worlds cannot load
without its biome registry (the saved Overworld settings retain those biome
references). Deployment requires a separate world migration or a fresh world;
the pack upgrade does not perform either operation. Preserve the existing world
before changing generation.

New terrain mods affect newly generated chunks; existing terrain is retained.
Take a saved-world snapshot before deployment. Use FTB Chunks' **Claim Manager**
inventory sidebar button to claim chunks, then Shift-left-click to force-load
them (Shift-right-click to stop loading).

`svc-router` accepts Simple Voice Chat UDP traffic on
internal port `34934`, while its webhook API is loopback-only. Both routers
run as dynamic, heavily sandboxed users. The game server is online-mode and
whitelist-only. Manage the shared player list in `whitelistedPlayers` in
[`minecraft.nix`](./services/minecraft.nix), then deploy each affected pack.
Console additions are temporary: the deployed whitelist is reapplied on restart.

Each `system.build.minecraftDeployments.<pack>` artifact includes its whitelist
application and a snapshot of the shared Minecraft download page. The
`deploy-<pack>` targets publish that page through the `minecraft-site` profile
and restart the selected server, whose OS whitelist unit invokes the pack's
`apply-whitelist` entry point. Rollback restores the selected generation's
whitelist and page. Nginx, TLS, and pack URL routing remain in the OS; the page's
version fields still follow each deployed pack through SSI.

For the one-time migration, first run `make deploy-minecraft` to populate all
three pack profiles and `minecraft-site`, then `make deploy-bob` to install the
profile-based whitelist units and Nginx root. Subsequent whitelist and page
updates need only pack deployment. Pre-migration pack generations lack these
entry points and cannot be rollback targets. A rollback
whose page cannot be activated restores the original pack profile and does not
restart the server.

Sierra's BIND server is authoritative for the internal `4amlunch.net` view.
`opnsense-dns-sync.service` reconciles its complete static record set from
[`opnsense-dns.nix`](./services/opnsense-dns.nix); Kea owns the delegated
`lan.4amlunch.net` subzone. Bob serves secondary copies of both forward zones
and their two IPv4 reverse zones, and performs recursion independently so DNS
continues working if Sierra is unavailable. DHCP advertises Sierra first and
Bob second on both LANs. Public-only Cloudflare names deliberately do not
resolve internally unless they are also added to that Nix record list.

Internet game traffic enters the `minecraft-tcp.4amlunch.net` Spectrum app on
TCP `25565`. Public DNS-only aliases `pwppp.4amlunch.net`,
`gigglesomething.4amlunch.net`, and `wabba-weewa.4amlunch.net` point to that app.
Spectrum forwards to Sierra's
current WAN IPv4, where DNAT sends TCP `25565` to Bob at
`10.42.0.2:25565` and a separate WAN pass rule admits only Cloudflare sources;
`mc-router` then selects the server from the requested hostname. The reconciler
refreshes the Spectrum origin every five minutes so WAN DHCP changes do not
require manual updates.

The Spectrum token in `secrets/cloudflare-spectrum.sops` is separate from the
ACME/tunnel token and is limited to the `4amlunch.net` zone with **Zone
Settings: Edit**. Sierra uses the URL-table alias `Cloudflare_Spectrum_IPv4`,
populated hourly from `https://www.cloudflare.com/ips-v4`. Its WAN TCP `25565`
pass rule accepts that alias as its only source; the corresponding port forward
redirects to `10.42.0.2:25565` with NAT reflection disabled.

Internet voice traffic remains on Playit UDP at `147.185.221.19:34934`,
forwarded to `127.0.0.1:34934`. Public `voice.4amlunch.net` DNS points to that
Playit IP and is DNS-only. Apply or inspect the declarative Cloudflare state
with:

```sh
sudo systemctl restart cloudflare-tunnel-sync
systemctl status cloudflare-tunnel-sync cloudflared-tunnel
```

## Storage

ZFS datasets back `/`, `/nix`, `/var`, `/var/lib/jackett`,
`/var/lib/minecraft`, `/var/lib/paperless`, `/var/lib/plexmediaserver`,
`/var/lib/postgresql`, `/var/lib/redis-paperless`, `/var/www`, and `/home`. Basket is
automounted over NFSv4 at `/nfs/Restic`, `/nfs/NixCache`, `/nfs/Plex`, and
`/nfs/Torrents`; Bob does not mount the `Brian` share.

Tandoor media stays on the parent `/var` dataset at
`/var/lib/tandoor-recipes/media`; no separate dataset is required.

OmniGraph also stays on the parent `/var` dataset, so the existing hourly
service snapshot includes its complete cluster root. Keep that root intact for
restore and upgrade rollback; a single graph export is not a full backup.

Bazarr, Jackett, Sonarr, rTorrent, and Plex keep separate service accounts.
Basket's NFS host entries for Bob on both `Plex` and `Torrents` use **Squash all
users** and map to the dedicated QNAP user `bob-nfs` and group `bob-media`. Those
identities have access only to the two media shares. This lets the services
share NFS data without sharing their local Unix identities or using QNAP's
generic anonymous account. NFS exports of the Paperless consume/export
directories separately map the single authorized client (`10.42.0.10`) to the
Paperless account with `all_squash`.

Bob's Restic server stores the primary `bob` and `deepthought` repositories
under `/nfs/Restic`. Clients use HTTPS and do not mount or know the
NFS storage path. Normal Restic commands and restores therefore use Bob's
NFS-backed endpoint.

Create the `NixCache` share on Basket with a 1 TiB quota and Bob
as its only NFS client. Squash all users to a dedicated `nix-cache` QNAP
account. Attic is the sole NFS writer; other hosts publish through its HTTPS
API. See the [cache runbook](../../docs/superpowers/plans/2026-07-10-harmonia-cache.md)
for bootstrap and client setup.

Bob serves the NFS primary through the append-only endpoint at
`https://restic.4amlunch.net`. Bob copies missing snapshots to the private
`4amlunch-restic` Backblaze B2 bucket daily at 05:30 for Bob and 06:00 for
Deepthought. The separate
append-only endpoint at `https://restic-b2.4amlunch.net` exposes that mirror
for disaster recovery. Both endpoints are available only through the private
networks. Bob and Deepthought have isolated repositories; only Bob's mirror
and weekly maintenance jobs have delete-capable B2 credentials. If NFS is
unavailable, use `sudo restic-bob-b2` on Bob or `sudo restic-deepthought-b2`
on Deepthought.

Bob service state is backed up from temporary ZFS snapshots at the start of
each hour.

Tandoor also writes an hourly zstd-compressed logical database dump to
`/var/backup/postgresql/tandoor_recipes.sql.zstd`; the next Bob service backup
captures it alongside the media directory. Restore the database dump and media
directory together while `tandoor-recipes.service` is stopped.

Minecraft keeps its two backup layers: Sanoid retains 24 hourly, 14 daily,
and 3 monthly snapshots on Bob, while Restic takes a consistent ZFS snapshot
after an RCON `save-all flush` and backs it up every four hours at 00:40,
04:40, 08:40, 12:40, 16:40, and 20:40. Deepthought backs up its home dataset
and a PostgreSQL logical dump hourly at 20 minutes past the hour. All backup
timers add up to 15 minutes of randomized delay.

After each successful B2 mirror, Restic retains hourly and four-hour snapshots
for 24 hours, daily snapshots for 7 days, and monthly snapshots for 6 months
on both NFS and B2. Weekly maintenance physically prunes unreferenced data and
checks both repositories. Backup, mirror, retention, and maintenance commands
wait up to two hours for repository locks.

Check or trigger the Bob jobs with:

```sh
systemctl status sanoid.timer restic-backups-bob-services.timer \
  restic-backups-minecraft.timer restic-maintenance-nfs.timer \
  restic-copy-bob.timer restic-copy-deepthought.timer \
  restic-maintenance.timer
sudo systemctl start restic-backups-bob-services.service
sudo systemctl start restic-backups-minecraft.service
journalctl -u restic-backups-bob-services.service \
  -u restic-backups-minecraft.service -u restic-copy-bob.service
```

The 1 GiB disk swap partition is retained and encrypted with a fresh random
key on every boot. Zram remains the higher-capacity primary swap. Hibernation
must not be enabled against randomly encrypted swap.

## Build, deploy, and verify

From Bob's `~/nix/WonkoOS` checkout, the root Makefile selects Bob from the
hostname:

```sh
make build
make switch
```

From Deepthought, use `make build-bob`, `make deploy-bob`, and `make boot-bob`.
After `make build-bob`, `make needs-reboot-bob` reports whether the build in
`result` changes Bob's booted kernel, initrd, or kernel modules. It does not
deploy or reboot. Bob cannot build or deploy Deepthought or Wintermute.

After deploying Bob, verify the native services and their listeners:

```sh
systemctl --failed
systemctl status nginx postgresql matrix-synapse paperless-web paperless-task-queue \
  tandoor-recipes postgresqlBackup-tandoor_recipes \
  protonmail-bridge unifi jackett jellyfin sonarr bazarr rtorrent minecraft-server-pwppp \
  mc-router svc-router playit atticd omnigraph
findmnt /nfs/Restic /nfs/NixCache /nfs/Plex /nfs/Torrents
ss -ltnup
curl --fail https://jellyfin.4amlunch.net/health
curl --fail --user bazarr https://bazarr.4amlunch.net/
curl --fail https://omnigraph.4amlunch.net/healthz
curl --fail https://4amlunch.net/.well-known/matrix/client
curl --fail https://4amlunch.net/.well-known/matrix/server
curl --fail https://matrix.4amlunch.net/_matrix/client/versions
sudo -u jellyfin test -r /dev/dri/renderD128
sudo -u jellyfin test -w /dev/dri/renderD128
# After forcing a lower-bitrate playback:
sudo grep -l -- '-hwaccel vaapi' /var/lib/jellyfin/log/FFmpeg.Transcode-*.txt
```

Before the first Minecraft deployment, replace the placeholder in
[`secrets/playit.toml.sops`](./secrets/playit.toml.sops) with the claimed
Playit agent secret. The service intentionally skips startup while the
placeholder remains. Also create `zpool/var/minecraft` and mount it at
`/var/lib/minecraft` on an already-installed Bob; the disko declaration creates
it automatically only during a fresh installation.
