# Phase 1 RED summary (pre-fix scorer, stacked on #13545 head 206fdf0e01)

- FAIL Doc pin: analyst table and SKILL.md name seven signals, run_health_unsealed, tool_failure >= 3, compaction >= 2
- FAIL R1 refusals, exit failures and 10 compactions before a 2.1 MiB tail fire tool_failure,compaction
- FAIL R2a Bash, Write and MCP hook refusals fire tool_failure at 3
- FAIL R2b two hook refusals fire tool_failure at threshold 2
- ok   R2c two hook refusals do not fire tool_failure at threshold 3
- ok   R3 the refusal form in non-error results does not fire tool_failure
- ok   R4 the refusal form mid-line does not fire tool_failure
- FAIL R5 spaced JSON with list-form refusal content fires tool_failure
- FAIL R6 [FAIL] results before a 4 KiB tail bound fire tool_failure
- ok   R7a one compact_boundary does not fire compaction
- FAIL R7b two compact_boundary records (one spaced, extra keys) fire compaction
- ok   R7c RETROSPECTIVE_COMPACTION_THRESHOLD=3 holds two boundaries below the threshold
- ok   R7d compact_boundary as a value or on a user record does not count
- FAIL R7e boundaries before a 4 KiB tail bound fire compaction
- FAIL R7f RETROSPECTIVE_COMPACTION_THRESHOLD=0 and =abc exit 2 (zero=0 abc=0)
- FAIL R8 refusals before a 4 KiB tail bound fire tool_failure
- ok   R9 a non-Claude transcript never fires compaction
- ok   R10 a 200,000-character PreToolUse: line without hook error: stays linear and clean
- FAIL R11 the whole-text fallback counts hook refusal lines
- FAIL R13 a refusal in the second tool_result block of a record counts
- ok   R14 a clean 2.1 MiB Claude transcript stays none
- FAIL R15 refusals in isSidechain records count
- FAIL R16 a fragment-only tail still selects the Claude arm and counts refusals
- FAIL R17 refusals carrying an invalid UTF-8 byte count
- ok   R18a a FIFO transcript is refused without blocking
- ok   R18b a symlinked transcript is refused

passes=114 fails=15
