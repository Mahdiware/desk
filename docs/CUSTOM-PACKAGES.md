# Custom DEB packages

The `package` command installs additional Debian packages from GitHub Releases
or direct download URLs without editing project source. The implementation is
`modules/packages/custom-debs.sh`; manifests are stored in
`~/.config/cloudshell-desktop/packages/<id>.conf` (mode `0600`).

## Adding a package

```bash
# Latest stable release, asset selected by architecture
cloudshell-desktop package add --name ripgrep --repo BurntSushi/ripgrep \
  --description 'Fast recursive search' --arch amd64,arm64

# Pinned tag with exact asset and checksum
cloudshell-desktop package add --name tool --repo owner/repo \
  --version v1.2.0 --asset tool_1.2.0_amd64.deb --sha256 <64-hex>

# Direct URL
cloudshell-desktop package add --name example \
  --url https://example.com/releases/example_amd64.deb --sha256 <64-hex>
```

`--repo` and `--url` are mutually exclusive. IDs must match
`[A-Za-z][A-Za-z0-9_-]*`. Use `--force` to replace an existing definition.

Install and inspect:

```bash
cloudshell-desktop package install tool
cloudshell-desktop package list
cloudshell-desktop package show tool
cloudshell-desktop package remove tool
```

`package remove` deletes only the definition; it deliberately does not
uninstall the system package. Remove that with APT if you want it gone.

## Manifest fields

| Field | Meaning |
|---|---|
| `ID` | local identifier |
| `DESCRIPTION` | human-readable note |
| `SOURCE` | `github` or `url` |
| `URL` | direct `.deb` URL (url source only) |
| `REPO` | `OWNER/REPO` (github source only) |
| `VERSION` | `latest` or an exact tag |
| `ASSET` | exact `.deb` asset filename |
| `ARCHITECTURES` | comma-separated supported architectures |
| `SHA256` | expected SHA-256 of the downloaded file |
| `DEPENDS` | extra APT packages to install first |
| `INSTALL_OPTIONS` | allowlisted APT flags |
| `POST_INSTALL` | local hook file path (opt-in) |

Manifests are parsed as data, never sourced. Unknown keys, duplicate keys,
invalid URLs and malformed hashes are rejected.

## GitHub asset selection

For `latest`, the API endpoint `/releases/latest` is used and draft/prerelease
releases are refused. For a pinned tag, `/releases/tags/<tag>` is used and the
prerelease check is relaxed because the tag was chosen explicitly.

Asset selection:

1. if `ASSET` is set, require an exact name match; otherwise
2. keep `.deb` assets whose names contain the detected architecture token
   (`amd64`/`x86_64`, `arm64`/`aarch64`, `armhf`/`armv7`) or an explicit
   `all` token;
3. if none match, fail with the available names;
4. if several match, fail and ask for `ASSET` rather than guessing.

## Verification and safety

Order of checks before `apt-get install`:

1. architecture compatibility from the manifest (if set);
2. download over HTTPS with retries;
3. SHA-256 verification using, in order: manifest `SHA256`, the GitHub asset
   `digest`, or a release `SHA256SUMS` asset;
4. if no checksum exists: `CHECKSUM_POLICY=auto` prints a loud warning and
   continues with HTTPS + DEB validation; `CHECKSUM_POLICY=require` fails;
5. `dpkg-deb` archive validation and a check of the DEB `Architecture` field;
6. installation through APT so dependencies resolve;
7. an entry appended to `~/.local/state/cloudshell-desktop/installed-packages.log`.

`INSTALL_OPTIONS` accepts only `--allow-downgrades` and
`--no-install-recommends`; any other token is rejected.

## Post-install hooks

Hooks are **not remote scripts**. `POST_INSTALL` must be a path under
`~/.config/cloudshell-desktop/packages/`, must already exist locally, and is
executed with `bash` as the current user — never with sudo — only when
`ALLOW_POST_INSTALL_HOOKS=true`. A warning is printed before execution. Leave
the setting at `false` unless you understand the hook you wrote.

## Troubleshooting

- *"no .deb asset matches architecture"* — set `ASSET` explicitly.
- *"unknown manifest key"* — check the field table above; values must not
  contain shell syntax.
- *"checksum mismatch"* — the asset changed; re-pin the version or hash.
- *"refusing to kill"* messages come from the port guard, not the package
  manager; pick a different service port.
