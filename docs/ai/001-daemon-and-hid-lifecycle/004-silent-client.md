# 001/004 — A client that connects and sends nothing

| | |
| --- | --- |
| **Status** | Implemented, in review |
| **Anchor date** | 2026-12-26 |

## Problem

The daemon reads each request on the main thread, and the read had no limit. A
client that connected and sent nothing stopped everything until it went away:

- `_ping` and all commands of other clients waited.
- The idle exit did not occur.
- `daemon stop` reported `stopped=false`, and SIGTERM had no effect.

The CLI sends its request directly after it connects, and its connection closes
when it is killed. So this needs a suspended CLI or another program on the socket.

## Change

- The daemon waits at most 2 s for a complete request. The time is for the whole
  request, so a client that sends one byte at a time does not get more. Then the
  daemon writes a line to its log and closes the connection, without executing
  what it got. A request must end with its newline, also when the client closes
  the connection.
- When the write of a request fails, the CLI sends it once more to the same
  daemon. Before, it always removed the socket and started a new daemon. With
  the limit, a CLI that was suspended for more than 2 s would leave a healthy
  daemon without a socket until its idle timeout. A failed write means that the
  daemon did not get the newline, so nothing is executed twice.
- When the second write fails too, the CLI reports that the command was not
  executed, and leaves the socket. It starts a new daemon only when it cannot
  connect.

## Decisions

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| Keep the read on the main thread | Read on a thread for each connection | It would change the order of requests from "first connected" to "first complete", and add the lifetime of these threads. That is more risk than this rare problem. |
| 2 s | 10 s | All others wait for this time. The CLI needs a few milliseconds. |

The variant with threads is worth its cost when more than one silent connection
at a time occurs in practice.

## Known limits

- Each silent connection holds up the others for 2 s, one after the other.
- When a suspended CLI continues at the moment the daemon closes, its write can
  succeed and get no answer. It then reports an unknown outcome, as for any other
  lost answer, and does not send again.
