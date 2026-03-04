# zToro

`ztoro` is a small Zig CLI for viewing eToro portfolio data in the terminal.

It supports:

- A lightweight menu-driven TUI
- A one-shot portfolio summary mode
- Instrument lookup by instrument ID
- Optional HTTP request/response debugging
- Credential loading from environment variables or the macOS Keychain

## Status

This project is early and intentionally small. The current terminal UI uses screen redraws and line input rather than raw terminal mode.

Credential storage is currently implemented for macOS only. Environment variables remain available as an explicit override path on any platform.

## Requirements

- Zig `0.15.2` (newer or older versions might not compile due to frequent std API changes)
- An eToro API key
- An eToro user key

## Build

```sh
zig build
```

The executable will be installed as `zig-out/bin/ztoro`.

You can also run it directly through Zig:

```sh
zig build run
```

## Configuration

`ztoro` looks for these credentials:

- `ETORO_API_KEY`
- `ETORO_USER_KEY`

If those environment variables are set and non-empty, they take precedence over stored Keychain credentials.

You can also override the API base URL:

- `ETORO_API_BASE_URL`

By default, `ztoro` uses `https://public-api.etoro.com`.

## Credential Management

On macOS, you can store credentials in the Keychain:

```sh
zig-out/bin/ztoro login
```

This prompts once for the API key and user key, then stores both in the macOS Keychain.

To inspect whether credentials are available:

```sh
zig-out/bin/ztoro status
```

To remove stored Keychain credentials:

```sh
zig-out/bin/ztoro logout
```

On non-macOS systems, `login` and `logout` are not supported yet. Use environment variables instead.

## Usage

```text
Usage: ztoro [--debug] [--once]
       ztoro login
       ztoro logout
       ztoro status
  --debug, --debug-http  Print the HTTP request and raw response
  --once                 Run the old one-shot report instead of the TUI
  login                  Prompt once and store credentials in macOS Keychain
  logout                 Remove stored credentials from macOS Keychain
  status                 Show whether credentials are set via env or Keychain
  -h, --help             Show this help
```

Run the default TUI:

```sh
zig-out/bin/ztoro
```

Run the one-shot summary:

```sh
zig-out/bin/ztoro --once
```

Enable HTTP debug logging:

```sh
zig-out/bin/ztoro --debug
```

If you prefer running through the build step, pass arguments after `--`:

```sh
zig build run -- --once
```

## Current TUI

The current menu offers:

- Portfolio summary
- Instrument lookup by numeric instrument ID
- Quit

Instrument lookup currently expects an eToro instrument ID such as `4238`.

## Development

Run the test suite with:

```sh
zig build test
```

## Contributing

Feature requests, bug reports, and code contributions are welcome.

Open an issue if you want to propose a feature, report a bug, or discuss current behavior. Open a pull request if you have a fix or improvement ready.

We accept:

- Issues for feature requests
- Issues for bug reports
- Pull requests for fixes and improvements

## Notes

- The API layer is kept separate from rendering so terminal output and HTTP logic do not depend on each other.
- Domain calculations live outside the transport layer so they are easier to test and reuse.
- The current Keychain backend shells out to the macOS `security` command, with a planned move to native macOS Security framework calls.
