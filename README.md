# Codex Usage

A macOS menu bar app that shows how much of your Codex usage is left.

The menu bar shows the remaining percentage for each main usage window,
such as 5 hours or 7 days. Click it to see your plan, reset times, additional
limits, banked resets, and [OpenAI status](https://status.openai.com).
You can turn off status checks in Settings.

Usage refreshes every 5 minutes and when you open the menu if the last
reading is more than a minute old. If a refresh fails, the menu bar dims
and the menu shows the time of the last successful reading.

## Requirements

- macOS 26 or later
- A recent [Codex CLI](https://developers.openai.com/codex/cli/) signed in
  with ChatGPT. Tested with version 0.177.4.
- Xcode 27 or later to build the app

## Install

```sh
make install
```

Open Codex Usage from Applications. To start it when you log in, choose
Settings… and turn on Open at login. To update, quit the app and run
`make install` again.

## Banked resets

When Codex reports banked resets, the menu shows how many are available.
Choose a reset, review the details, and confirm with **Use Reset**.
Resets with expiration dates appear soonest first. Codex may list fewer
resets than the total. If it supplies only a count, **Use a banked reset…**
lets Codex choose the next one.

The app checks availability again before spending a reset. It refreshes
usage after each attempt, even if the reply was lost. If the result is
unclear, check the updated balance before trying again.

## Sign-in and troubleshooting

The app starts `codex app-server` through your login shell and uses its
[stdio protocol](https://developers.openai.com/codex/app-server/).
Codex handles sign-in and token renewal. The app never reads your credentials.

If usage is unavailable, check that `codex --version` works in Terminal
and run `codex login` to sign in with ChatGPT. Update the CLI if it
doesn't support reset credits.

To view errors, run

```sh
log stream --predicate 'subsystem == "dev.gurney.codex-usage"'
```

## Development

```sh
make test   # run tests against local fixtures
make app    # build and sign build/Codex Usage.app
make run    # build and open the app
```

## License

MIT
