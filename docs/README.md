# QAPDA documents — read before building

| File | What it is | Status |
|---|---|---|
| `prd/QAPDA_PRD_v2.md` | The product requirements, as Markdown for AI sessions (converted from the Word file) | Approved |
| `prd/QAPDA_PRD_v2.docx` | The same PRD as the Word original | Approved |
| `architecture/ARCHITECTURE.md` | How the platform is built: stack, data, money, security, scale, testing, build order | Approved 20 Nov 2026 |
| `OPEN-QUESTIONS.md` | Decisions still needed from Param, with the defaults used until answered | Open |
| `reference/product-creation-admin.html` | Param's sample product-creation screen — the model for the Brand Panel listing flow (PRD Section 15) | Design reference |

## Which rule wins
1. Param's latest instruction (recorded in `decisions/`)
2. `CLAUDE.md` key business rules
3. PRD Sections 14–26 (newer additions) over Sections 1–13 where they conflict
4. Module specs in `specs/`

PRD Sections 1–13 are the original May 2026 document; where they mention a fixed 30% margin or a deposit,
Sections 17 and 18 replace them. If the PRD is unclear, stop and ask Param — do not invent a rule.
If the PRD changes, update both the .docx and the .md in the same commit.
