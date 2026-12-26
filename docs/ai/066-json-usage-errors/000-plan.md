# 066 — JSON envelope for usage errors

| | |
| --- | --- |
| **Status** | Implemented, in review |
| **Anchor date** | 2026-12-26 |
| **Related** | [GitHub #125](https://github.com/lycorp-jp/sim-use/issues/125) |

## Problem

With `--json`, an error of `run()` gives an envelope. An error of the parser or
of `validate()` comes before `run()`: stdout was empty, stderr had plain text,
and the exit code was 64. All 76 leaf commands did this (`cf68321`, `--json`
and an unknown flag). An agent that reads JSON had to read free text for its
most ordinary mistake, a wrong command line.

## Change

Both builds start the root command through `CommandLineEntry`. When the command
line does not parse and has `--json`, it writes one line to stdout:

```json
{"error":"Alias '@1' cannot be combined with --id.","hint":"Usage: sim-use tap [<options>] [<alias>]\n  See 'sim-use tap --help' for more information.","ok":false,"usage":true}
```

The text on stderr and the exit code do not change. The redirects that come
before the parser do the same (`sim-use key`, and the verbs that the Linux build
does not have).

A `--json` that the root or a namespace does not have stops the parser with
`Unknown option '--json'`, also when the real mistake is another one. stderr
keeps that text. For the envelope the arguments are parsed again, first with
`--json` at the end and then without it, to give the mistake to correct:

| Command line | `error` |
| --- | --- |
| `no-such-command --json` | `Unexpected argument 'no-such-command'` |
| `--json devices --nope` | `Unknown option '--nope'` |
| `--json devices` | `` `--json` must come after the command. `` |
| `ios --json` | `` `--json` needs a command. `` |
| `daemon start --device none --json` | `Unknown option '--json'`, as it really has none |

## Decisions

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| Catch at the entry point | Move the checks from `validate()` to `execute()` | One place covers all commands, also later ones. Some checks must run before the slow search for devices. |
| All errors of the parser | Only `ValidationError` | An unknown flag and a bad number need the same correction. |
| New key `usage: true` | The exit code only | A caller that sees only stdout can separate "correct the command" from "look at the device". |
| `hint` is the text after the message | A key of its own for the usage line | ArgumentParser gives only the complete text. Its help for a missing value is useful too. |
| `--json` counts at every place before `--` | Ask the parsed command | There is no parsed command. After `--` it is text, for example for `type`. |
| Also for `stream-video --json` | Leave it out, as stdout is for video | The command fails before the first byte of video. |

`--help` and `--version` come out of the parser as errors too. They stay plain
text with exit code 0.

## Limits

- `daemon start` looks for the device in `validate()`. When it finds none, the
  envelope has no `usage` and the exit code is 1, as for all other commands.
- `android tap` without a target and `init --json` without `--client` are found
  in `run()`. They have an envelope without `usage`, and exit code 1, as before.
- A caller that reads stdout and stderr as one stream gets the JSON and the text.
