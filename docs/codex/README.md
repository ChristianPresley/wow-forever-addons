# WoW: Forever addons codex

What we know about how the leading addons build their features, how this client (interface
16001, Midnight addon restrictions) limits them, what our addons do, their known defects, and the
changes agreed with each owner. Written by the research sessions; one file per topic.

## Topics

| Topic | File | Owners concerned |
|---|---|---|
| Maps, quests, navigation, coordinates and pins | [maps-quests-navigation.md](maps-quests-navigation.md) | Atlas, Quests, Compass, Gather |
| Debugging, taint, error capture, profiling, secret values | [debugging-and-tracing.md](debugging-and-tracing.md) | all |
| Bags | [bags.md](bags.md) | Bags |
| Auctions | [auctions.md](auctions.md) | Auctions |
| Damage meter | [damage-meter.md](damage-meter.md) | Meter |
| Testing, harness, probe, CI, linting | [testing-ci.md](testing-ci.md) | Harness, all |
| Linting and API checks | [linting-and-api-checks.md](linting-and-api-checks.md) | Harness, all |
| Crash reports | [crash-reports.md](crash-reports.md) | Harness, all |

## Style of every topic file

1. H1 title, then `Sources checked: <date>`.
2. Sections in this order: **How leading addons do it**, **How this client restricts it**,
   **What our addons do today** (cite `addons/<Addon>/<File>.lua` or `tools/...`), **Known defects**
   (links), **Agreed changes** (table: rank, owner, change).
3. Each claim about another addon is marked **(confirmed)** with its source, or **(unverified)**.
4. Techniques only: no third-party code or data. State a licence before suggesting any reuse.

## Corrections already folded in

- Gather already draws world pins through `ForeverAtlasAPI`.
- Bags already batches item redraws.
- Harness already compares the stand-in with probe answers (build 71091).
- Auctions already rounds to whole silver, except the post-queue fallback.
- Lua 5.1 cannot raise errors on `==` or `if` with secret values without a source rewrite.
