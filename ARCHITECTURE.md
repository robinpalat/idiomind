# Idiomind Bash/YAD — architecture map

**Scope:** the Bash/YAD implementation contained in `Dev/`.  
**Canonical subsystem document:** `LEARNING_REVIEW_ENGINE.md` for learning tracking, review states, intervals, repairs and task semantics.  
**Canonical product source:** `Dev/`. `Repository/` is the consolidation/release workspace; `Web/` is out of scope for this document.

This document describes the architecture as it is actually implemented. It is a map, not a redesign proposal.

---

## 1. Architectural style

Idiomind is a **Unix-oriented modular monolith** built from Bash scripts, YAD dialogs, SQLite databases, flat files and system utilities.

Its architecture is convention-based rather than framework-based:

- scripts own use cases;
- filesystem conventions define extension points;
- SQLite and flat files define persistence contracts;
- environment variables define the execution context;
- YAD provides the GUI;
- external command-line tools provide media, image, network and text-processing capabilities.

The design deliberately favors direct, inspectable workflows over a conventional application server or a compiled monolith.

---

## 2. Directory map

```text
Dev/
├── main.sh                 entry point, session bootstrap, command dispatch, topic UI loop
├── idiomind                CLI launcher for main.sh
├── mngr.sh                 topic/item management, state transitions, list rebuilding
├── add.sh / cnfg.sh        content-add and settings entry points
├── bcle.sh / chng.sh       playback loop and topic-switch integration
├── stop.sh                 process/UI/audio teardown
├── vwr.sh / play.sh        viewer and playback adapters
├── applications/           desktop entry
├── default/                c.conf, sets.cfg, vars: execution context and domain constants
├── gui/                    YAD/GTK adapters and presentation logic
├── ifs/                    application services, common utilities and integrations
│   ├── cmns.sh             common runtime, SQLite wrappers, locks, review/list helpers
│   ├── tls.sh              index, repairs, translations, images, tasks, stats, backup
│   ├── idmnd.sh            .idmnd import/export and transactional installation
│   ├── grmr.sh             grammar-color module
│   ├── rename_txn.sh       identity-preserving rename transactions
│   ├── notes.sh            note/resource persistence helpers
│   └── extensions/         command registry, startup, add/export/main/play/practice hooks
├── practice/               practice modes, consolidation, terminal UI
├── addons/                 discoverable add-ons and their resources
├── locale/                 gettext catalogs
├── images/ icons/ mime/    static resources
├── tests/                  regression suites and experiments
└── tools/                  development/fetching/batch utilities
```

`Repository/` is intentionally separate and is not a second development tree.

---

## 3. Execution context and entry points

### 3.1 Entry points

| Entry point | Responsibility |
|---|---|
| `idiomind` | CLI launcher; delegates to `main.sh`. |
| `main.sh` | Session bootstrap, command resolution, topic UI and orchestration. |
| `gui/tray.sh` | System-tray adapter; invokes Bash dispatcher and reads `$DT/tasks`. |
| `bcle.sh` | Playback loop. |
| `chng.sh` | Topic/app switching and add-on integration. |
| `cnfg.sh` | Settings UI. |
| `add.sh` | Add-content UI/flow. |
| `ifs/extensions/commands/core` | Declarative command manifest resolved by `main.sh`. |

### 3.2 Execution context

`default/c.conf` defines the shared process context:

- `DS`: installation/development root, normally `/usr/share/idiomind`;
- `DT`: per-user temporary runtime directory;
- `DM`, `DM_tl`, `DM_tls`: topic data roots;
- `DC_s`, `DC_tlt`: configuration and active-topic configuration;
- `tpc`, `tpe`: active topic and pending topic;
- `cfgdb`, `shrdb`, `tlngdb`, `tpcdb`: databases;
- language, UI and add-on roots.

This context is loaded by most executable scripts. It is effectively the application’s runtime contract.

**Development mode:** `/usr/share/idiomind` is a symlink to the development tree. Scripts that call the installed path therefore execute `Dev/` directly. This is intentional and must not be replaced by a physical directory while this workflow is in use.

### 3.3 Dependency rule

The practical rule is:

```text
entry points / adapters
        │
        ▼
application flows (main, mngr, tls, idmnd, practice)
        │
        ▼
common services (cmns, grmr, rename_txn, notes)
        │
        ▼
persistence and host utilities (files, SQLite, YAD, ImageMagick, curl, ffmpeg, ...)
```

The rule is convention-based. It is not mechanically enforced by the shell runtime. New code should respect it even though Bash cannot enforce it.

---

## 4. Responsibility map

### 4.1 Presentation adapters

- `gui/topic.sh`, `gui/vwr_ui.sh`, `gui/vwr_term.sh`, `gui/play_present.sh`, `gui/tray.sh`.
- Responsibilities: YAD/GTK construction, user interaction, formatting for display.
- They may call application services, but they should not introduce new persistence rules.

### 4.2 Application flows

- `main.sh`: session and command orchestration.
- `mngr.sh`: topic lifecycle, state transitions, editing, deletion, renaming.
- `ifs/tls.sh`: index generation, repairs, translations, tasks, backup, images.
- `ifs/idmnd.sh`: import/export transactions.
- `practice/strt.sh`: practice session state machine.
- `practice/consolidation.sh`: evidence and origin consolidation.

These scripts coordinate services and persistence. They are the main place where side effects occur.

### 4.3 Common runtime

- `ifs/cmns.sh`: shared helpers, SQLite wrappers (`cdb`, `tpc_db`), locks, cleanup, review calculation, list rebuilding, identity resolution.
- `ifs/rename_txn.sh`: transactional rename.
- `ifs/grmr.sh`: grammar-colour rules.
- `ifs/notes.sh`: note/resource storage.
- `ifs/stats.sh`, `ifs/stat_render.sh`: statistics and terminal rendering.

### 4.4 Extension layer

- `ifs/extensions/` contains extension points, not modules with a single owner.
- `addons/` contains discoverable add-ons.
- `addons/menu_list` is the current implicit add-on registry.
- `addons/<Addon>/cnfg.sh` is the real add-on entry point.
- `ifs/extensions/commands/` declares command integrations; `main.sh` resolves them.

**Contract note:** `addons/README.md` currently documents `conf.sh`, while the code uses `cnfg.sh`. Treat `cnfg.sh` as the implementation contract until the documentation is corrected.

### 4.5 External integrations

- Translation and TTS scripts under `addons/Resources/scripts/`.
- Feeds, podcasts, speech-to-text and image helpers.
- External commands are invoked directly; no universal provider abstraction exists in Bash.

---

## 5. Extension system

There are two layering mechanisms:

1. **Add-on discovery:** directories under `addons/`.
2. **Extension points:** directories under `ifs/extensions/` such as `start/`, `add/`, `main/`, `play/`, `practice/`, `export/`, `change/`, `commands/`.

An add-on may integrate through multiple extension points. The filesystem is the registration mechanism.

### Adding a new add-on

1. Create `addons/<Name>/cnfg.sh`.
2. Include the add-on in `addons/menu_list` when it must appear in the UI.
3. Add integration scripts only under the relevant `ifs/extensions/` points.
4. Reuse `cmns.sh` and existing topic/database helpers.
5. Document its entry points and any environment variables it expects.
6. Add tests under `tests/`.

### Adding a core command

1. Add a line to `ifs/extensions/commands/core`.
2. Point the target either to an internal function (`@name`) or a wrapper under `ifs/extensions/commands/core.d/`.
3. Keep the wrapper as a thin adapter; place logic in the owning module.

---

## 6. Persistence

### Per-topic files

| Path | Meaning |
|---|---|
| `.conf/data` | Flat item lines: `trgt{...}srce{...}...type{...}` |
| `.conf/index` | Display artifact generated by `colorize` |
| `.conf/stts` | Current topic state |
| `.conf/stts.bk` | Previous state for inactive topics |
| `.conf/note` | Topic note |
| `.conf/practice/log1..log3` | Practice logs |
| `.conf/translations/` | Source-language translations |

### SQLite

- Per-topic database `.conf/tpc`: `Data`, `learning`, `learnt`, `words`, `sentences`, `marks`, `reviews`, `config`, `id`, practice tables.
- Shared language database `.share/data/config`: `topics`, `T1..T10`.
- Global config database: language and options.
- Translation memory database.

### Data ownership

- `data` and `tpc` are paired sources of truth and are reconciled by identity-aware repair logic.
- The review engine has its own canonical document: `LEARNING_REVIEW_ENGINE.md`.
- Do not add a new persistence format without documenting the migration and repair path.

---

## 7. Testing

Tests live under `tests/`.

Conventions:

- Bash tests are self-contained scripts named `test_*.sh`.
- Python tests support pack/migration helpers.
- Tests should use temporary `HOME`, `USER` and `DT` directories.
- Tests that invoke scripts loading `c.conf` must isolate `USER`, because `DT` is derived from it.
- `tests/test_tasks_isolation.sh` is the guard for task-file and temporary-directory contamination.
- `tests/test_review_engine.sh` and related suites cover the learning-review subsystem.
- Tests must not modify real user topics, databases or the real task file.

Recommended invocation:

```bash
cd Dev
bash tests/test_<name>.sh
```

There is currently no single repository-wide CI test runner; suites are invoked individually.

---

## 8. Development and release workflow

```text
Dev/  ── develop, run via /usr/share/idiomind symlink, test
  │
  └── deliberate synchronization via tools/idiomind_sync
                       │
                       ▼
              Repository/ (release workspace)
                       │
                       ▼
              Debian packaging / publication
```

- `Dev/` is the active development tree.
- `/usr/share/idiomind` points to `Dev/` for real-system testing.
- `Repository/` is not required to be identical to `Dev/` at all times.
- `tools/idiomind_sync` classifies, compares and copies authorized files. It is not an automatic post-edit hook.
- `Repository/idiomind-0.3.2` and `Repository/idiomind-addons-0.1.3` contain release Git histories.
- Do not push, publish or rewrite release history without explicit authorization.

---

## 9. Development conventions

- Prefer extending existing modules over creating parallel ones.
- Keep `main.sh` as orchestration, not as a new domain library.
- Keep persistence rules inside the owning module/service.
- Keep YAD formatting inside `gui/`.
- Use `gettext` for user-facing strings.
- Validate file paths and SQL values; escape before constructing SQL.
- Reuse `cmns.sh`, `rename_txn.sh`, identity helpers and locking utilities.
- Do not assume `Repository/` tracks every development-only file.
- Document new contracts and extension points in this file or a specialized document.
- Do not duplicate `LEARNING_REVIEW_ENGINE.md` rules here; link to it.

---

## 10. Known architectural debt

- Global context variables create implicit coupling across scripts.
- Several modules and functions are very large (`main.sh: topic()`, `ifs/tls.sh: check_index()`, `mngr.sh: edit_item()`, `practice/strt.sh`).
- Add-on documentation and implementation disagree on `conf.sh` vs `cnfg.sh`.
- Some tests rely on real-system paths unless carefully isolated.
- The release workflow is manual and depends on `tools/idiomind_sync`.
- There is no single test runner or CI configuration.
- Some user-facing paths still assume `/usr/share/idiomind`.

These are known constraints, not reasons to rewrite the Bash architecture.

---

## 11. Criteria for future changes

1. Preserve the `Dev` → `/usr/share/idiomind` symlink workflow.
2. Preserve file and SQLite contracts unless a migration is documented and tested.
3. Keep the Bash/YAD implementation as the primary source described here.
4. Update this document when directory responsibilities or extension contracts change.
5. Update `LEARNING_REVIEW_ENGINE.md` only for changes to the review subsystem.
6. Synchronize to `Repository/` deliberately, never automatically.
7. Add regression tests for every contract change.
