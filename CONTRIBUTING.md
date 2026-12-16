# Contributing

Thank you for helping improve Cloud Shell Desktop.

Repository: **https://github.com/Mahdiware/cloudshell-desktop**
Project author and maintainer: **Mohamed Abdifatah Jama (Mahdiware)**.

## Ground rules

- Keep the project primarily Bash. Use Python 3 only where structured parsing
  (GitHub JSON, XML) materially reduces risk.
- One module, one responsibility. Do not add placeholder modules or duplicate
  helpers across files.
- Never source configuration or manifests as shell code.
- Never kill a process solely because it owns a configured port.
- Do not introduce unauthenticated remote access by default.

## Development setup

```bash
git clone <your-fork> && cd <repo>
make check      # shellcheck + bash -n
make test       # isolated tests; installs nothing
```

ShellCheck 0.9+ and Bash 4.4+ are expected. See
[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for module contracts and
[docs/TESTING.md](docs/TESTING.md) for test conventions.

## Adding a provider

1. Add `modules/<kind>/<id>.sh` implementing the documented functions for that
   registry (`lib/desktops.sh`, `lib/remote.sh`, `lib/applications.sh` or
   `lib/themes.sh`).
2. Add a line to `config/components.conf`.
3. If it needs new user options, add them to `config/defaults.conf` and a
   validator to `lib/validation.sh`. No other core file should need changes.
4. Add documentation and at least one non-destructive test.

## Pull requests

- Small, focused changes with a clear rationale.
- Update `CHANGELOG.md` for user-visible changes.
- Do not bump the version in a feature PR unless requested.
- Do not commit generated logs, local config, or downloaded DEBs.

## Reporting bugs

Use the issue templates. Include `cloudshell-desktop doctor` output (redact
hostnames/tokens), the command you ran, expected vs actual behaviour, and the
relevant part of `cloudshell-desktop logs`.

## License

Contributions are accepted under the MIT License. See [LICENSE](LICENSE).
