# 0002 Feature switches live in the database — 20 Nov 2026

New features ship off (CLAUDE.md rule 7). Switches are rows in `config.feature_switches`: one row for everyone,
plus optional rows for single organisations so a feature can be tried with pilot franchisees first.
Apps ask `config.switch_on('<key>')`; only QAPDA (service role) can change a switch, and every change should be
written to `audit.events`. No third-party flag service is needed at this size.
