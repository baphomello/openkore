# Stalkore status

This optional plugin displays read-only session telemetry. Set
`STALKORE_TELEMETRY_DIR` to the absolute local directory containing `redirect.json`
before starting OpenKore, then use `stalkorestatus`. Without the environment
variable, it registers no command or hooks. Network paths are not supported.

The version 1 record contains a redirect process identity and heartbeat, plus
zero or more session observations. Each session carries both X-Kore socket endpoints,
connection generation, client process identity and heartbeat, and observed
mode, modal and disconnection values. The client identity includes a positive
epoch that changes when its observation is invalidated. FILETIME creation values are decimal
strings. Counters and ports accept canonical decimal JSON numbers or decimal
strings up to 2^53 - 1; values outside the range are unknown.

The observer matches both endpoints of the live X-Kore socket and tracks both heartbeats using a
monotonic five-second lease. The redirect and client observations also carry
independent Windows `GetTickCount` samples, checked modulo 2^32 with a five-second
maximum age. A new session is unknown until both counters advance.
Missing, invalid, ambiguous, stale or disconnected sources are unknown. The
observed mode and modal are informational; `connection=unconfirmed` is always
reported. The telemetry never authorizes OpenKore actions.

The 32-bit tick wraps about every 49.7 days. A seemingly fresh tick by itself
cannot prove a live connection or authorize actions, including after a full wrap.

On Windows the opt-in observer uses `Win32::API` to accept fixed, removable and
RAM drives and reject network or unknown drive types. It remains disabled if
the module or drive-type query is unavailable.

The plugin polls after the initialized main loop. X-Kore may block while waiting
for a client, so neither polling nor the console command runs during that wait.
