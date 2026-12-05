# Learning tracking and spaced-review engine — canonical reference

**Status:** canonical reference for the Bash/YAD implementation in `Dev/`.
**Scope:** topic lifecycle, `stts`, review history, intervals, task-list derivation, practice integration, persistence, repairs, and UI correspondence.
**Date of record:** 2026-12-05.
**Implementation:** Bash scripts under `Dev/`, SQLite per-topic databases, shared language database `shrdb`, and YAD notebooks.

This document describes the implementation as it exists after the consolidation work. It is not a rediseño: the interval model, the `stts` state machine, and the product’s learning philosophy are preserved. The document distinguishes **normative model rules** from **implementation details and repair policies**, and explicitly marks reserved or still-debatable behaviour.

**Conformity revision:** NC-01 (`mark_to_learn` with `count >= 9`), NC-02 (`restart_topic` task refresh) and NC-03 (T5 condition) were resolved during the final consolidation; the corresponding rules and tests are included below.

---

## 1. Purpose and principles

The subsystem answers four product questions:

1. Is a topic still being learned, waiting for review, ready for review, or mastered?
2. When is the next review due?
3. Which notes belong to `learning` and which to `learnt`?
4. Which operational tasks should be shown to the user?

Principles:

- The topic is the unit of review, not the individual note. A topic has one review history and one operational state.
- Review dates are historical facts. They are never invented except when repairing a corrupt history.
- The review interval belongs to the review count, not to the calendar date itself.
- Operational state (`stts`) and mastery level (Fresh/Familiar/Mastered) are related but not identical.
- Practice, learning-list membership, and review scheduling are separate concerns that are synchronized at defined points.
- Repair must prefer preserving valid history over destructive resets.
- The original Bash contracts and SQLite schema are preserved.

---

## 2. Terminology

| Term | Meaning |
|---|---|
| Topic | A language-learning collection with one `.conf` directory and one `tpc` database. |
| Note / item | A word, expression, or sentence stored in `data` and `Data`. |
| `stts` | Single integer state stored in `.conf/stts`. |
| `reviews` | One SQLite row with `date1..date10`; each non-empty field is a completed review date. |
| `count_date_reviews` | Number of valid, compacted review dates. |
| `notice[]` | Interval table indexed by review count. |
| `TM` | Days elapsed since the latest valid review date. |
| `days_to_review` | Duration of the current interval. |
| `days_remaining` | `days_to_review - TM`, clamped at 0. |
| `days_to_review_porcent` | `100 * TM / days_to_review`; can exceed 100. |
| `repass` | Config latch written by `mark_to_learn`; used by `tpc.sh` to force mastered when `> 8`. |
| `learning` | Notes currently being learned/reviewed. |
| `learnt` | Notes already mastered at note level / topic mastered. |
| `learning unit` | One topic-level learning cycle; reviews increment the unit. |
| Fresh / Familiar / Mastered | Classification derived from review count and `stts`, not an operational state. |
| T1..T10 | Shared task lists in `shrdb`; each has a specific operational meaning. |

---

## 3. Architecture and components

| Component | File / function | Responsibility |
|---|---|---|
| Topic entry / UI loop | `main.sh: topic()` | Reads state, builds labels, opens notebook, re-renders after transitions. |
| Startup scan | `main.sh` around `new_session()` | Clears and rebuilds T1–T4/T7, advances review states, fills T10. |
| State transitions | `mngr.sh: mark_as_learned_topic`, `mark_as_learned_topic_ok`, `mark_to_learn_topic` | Writes `stts`, review dates, lists, origins, practice cleanup. |
| Temporal calculation | `ifs/cmns.sh: calculate_review()` | Computes `TM`, interval, remaining days, percentage; repairs invalid history. |
| Topic activation / inactive handling | `ifs/tpc.sh` | Creates missing DB/state, re-enables `0/12`, advances review states. |
| Repairs | `ifs/tls.sh: check_index()` and `_restore()` | Repairs state, reviews, config, `id`, index, derived lists. |
| Task derivation | `ifs/extensions/start/update_tasks.sh` | Builds `$DT/tasks` from T1–T10. |
| Task dispatch | `ifs/tasks.sh` | Maps visible labels back to actions. |
| Batch maintenance | `ifs/extensions/start/update_lists.sh` | Deactivates old topics, rebuilds T5/T6/index, auto-promotes eligible learning notes. |
| Statistics | `ifs/stats.sh`, `ifs/stat_render.sh` | Buckets operational states and Fresh/Familiar/Mastered stages. |
| Practice | `practice/strt.sh` and `practice/consolidation.sh` | Selects notes, writes practice logs/evidence, records session outcomes. |
| Topic UI | `gui/topic.sh: notebook_1/2/3`, `dialog_1` | Presents status, schedule, actions, notes, learned list. |

---

## 4. State model

### 4.1 Operational states (`stts`)

| `stts` | Canonical meaning | Written by |
|---|---|---|
| `0` | Inactive / paused. Prior state is preserved in `stts.bk`. | `update_lists.sh` for topics older than 80 days. |
| `1` | Learning / new. No review cycle completed, or a new learning cycle. | New topics, imports, restart, repairs. |
| `2` | Mastered / learned topic. | `mark_as_learned_*` after 9 reviews, `mark_to_learn` when reviews >= 9, `main.sh` when opening a topic with reviews >= 9, `tpc.sh` when `repass > 8`. |
| `3` | Waiting for the next review, odd track. | `mark_as_learned_*`. |
| `4` | Waiting for the next review, even track. | `mark_as_learned_*`. |
| `5` | Reopened learning/review cycle, odd track. | `mark_to_learn_topic`. |
| `6` | Reopened learning/review cycle, even track. | `mark_to_learn_topic`. |
| `7` | Review due, odd track. | Startup / `tpc.sh` when interval reaches 100%. |
| `8` | Review due, even track. | Startup / `tpc.sh` when interval reaches 100%. |
| `9` | Overdue / review-reminder stage, odd track. | Startup / `tpc.sh` when interval reaches 150%. |
| `10` | Overdue / review-reminder stage, even track. | Startup / `tpc.sh` when interval reaches 150%. |
| `11` | Add-on state (Podcasts). | Add-ons. |
| `12` | Legacy inactive; treated like `0`. | No current writer in `Dev/`; reader compatibility. |
| `13` | Repair/uninitialized sentinel. | Missing/invalid state paths and repairs. |
| `14` | Legacy active state accepted by `tpc.sh`; no current writer found. | Legacy compatibility. |

Parity pairs are intentional:

- waiting: `3` / `4`
- reopened learning: `5` / `6`
- due: `7` / `8`
- overdue: `9` / `10`

The even/odd track is preserved across transitions and affects notebook image/parity. The transition at review 4 changes the track once (`stts + 1` when appropriate), reflecting the Fresh→Familiar shift.

**Terminology note:** `9/10` are the overdue or “review reminder” stage in statistics and task derivation. The literal label `Second reminder to review` is a reserved index-10 label and is not the UI name of `9/10`; the topic UI shows `Ready for the Nth review` for those states.

### 4.2 Review count and level

`count_date_reviews` is the number of valid review dates after repair and compaction.

| Condition | Level |
|---|---|
| `stts = 2` or `count >= 9` | Mastered |
| `count >= 4` | Familiar |
| otherwise, `1 <= stts <= 10` | Fresh |
| `stts = 0/12` | Inactive |
| outside the topic states | Unclassified |

The canonical classifier is `ifs/cmns.sh: topic_level_from_values()`.

---

## 5. Transition diagram

```text
                    new topic / import / restart
                                │
                                ▼
                             ┌─────┐
                             │  1  │ Learning
                             └──┬──┘
                                │ mark_as_learned (count 0)
                                ▼
                      ┌──────────────────┐
                      │    3 / 4         │ Waiting for review
                      └──┬────┬──────┬───┘
          interval 100%  │    │      │ Review Again / mark_to_learn
                         ▼    │      ▼
                    ┌────────┐│   ┌─────┐
                    │ 7 / 8  ││   │5 / 6│ Reopened learning
                    └─┬───┬──┘│   └──┬──┘
          interval 150%│   │  │      │ mark_as_learned count<=8
                        ▼   │  │      ▼
                    ┌───────┐│  │   3 / 4
                    │ 9 / 10││  │
                    └───┬───┘│  │
                        │    │  │
                        └────┴──┴──► Review Again / mark_to_learn
                                     count < 9 -> 5/6
                                     count >= 9 -> 2

  1 / 5 / 6 ── mark_as_learned count > 8 ──► 2 (all Data in learnt)
  2 ── restart_topic ──► 1
  0 / 12 ── reactivation from stts.bk ──► previous state

states 3/4/7/8/9/10: review completed → next review count.
states 5/6: whole topic returned to learning (all Data in learning, repass = count).
state 2: mastered; all Data in learnt.
```
`mark_as_learned` only runs from `stts` `1`, `5`, or `6`. `mark_to_learn` transitions waiting/due states to `5/6`, or to `2` when the review count is already 9 or more.

---

## 6. Topic lifecycle

1. **Creation / import:** state `1`, empty review row.
2. **Learning:** notes are in `learning`; practice logs/evidence may exist.
3. **First mark as learned:** `date1 = today`, state `3`; practice logs are wiped; notes move to `learnt` under the current forced transition.
4. **Waiting:** state `3/4`; `calculate_review` computes the next interval.
5. **Due:** at 100% of the interval, state becomes `7/8` and the topic appears in review tasks.
6. **Overdue:** at 150%, state becomes `9/10`.
7. **Review Again:** `mark_to_learn` reopens the topic as `5/6` when `count < 9`, returns all notes to `learning`, clears origin/pending/evidence, and preserves the review count in `repass`. When `count >= 9`, it consolidates the topic as `2` and moves all notes to `learnt` instead of reopening.
8. **Finalize review:** `mark_as_learned` records the next date and either returns to waiting or reaches mastered when the review count exceeds 8.
9. **Mastered:** state `2`; all Data is in `learnt`; T10 membership prevents practice/Play tasks from being generated for the topic. This invariant is preserved by both `mark_as_learned` and `mark_to_learn` when `count >= 9`.
10. **Inactive:** topics untouched for more than 80 days become `0`; prior state is kept in `stts.bk`.
11. **Reactivation:** `tpc.sh` restores `stts.bk`, creates missing DB/state, recalculates review status, and applies 100%/150% promotion.
12. **Restart:** state `1`, reviews/learning/learnt cleared, evidence/origin/pending cleared, `repass=0`, all Data returned to learning, T1–T10 cleared for the topic, practice directory wiped, index regenerated and `$DT/tasks` refreshed.

---

## 7. Tracking and spaced-review rules

### 7.1 Interval table

`default/sets.cfg` defines:

```text
notice = (0, 4, 7, 7, 10, 15, 15, 20, 30, 60)
```

`notice[count]` is the duration of the interval after `count` completed reviews.

### 7.2 Mark as learned

From `stts` `1`, `5`, or `6`:

- `count = 0`: write `date1 = today`; `stts = 3`.
- `count > 0`:
  - if `count == 3` and `stts` is odd, increment `stts` once (Fresh→Familiar parity shift);
  - if `count > 8`: write `date9 = today` and set `stts = 2`;
  - otherwise: increment count, write `date{count} = today`, and set `stts = 3` for odd or `4` for even.
- Practice logs are wiped.
- `Learned_origin` receives manual/auto origin; `Learned_pending` is consumed.
- The forced transition moves all Data notes to `learnt`.
- T1–T10 entries for the topic are deleted and tasks are refreshed.
- The operation requires a non-empty `data` file; otherwise it exits without changing state.

**Important:** the ninth date is the mastery/finalization date. On finalization after nine reviews, `date9` is rewritten with the current date. `date10` exists in the schema but is not written by the normal transition. This is documented as a pending decision in §16.

### 7.3 Mark to learn / Review Again

- If `count >= 9`, state becomes `2` (mastered). The forced transition uses `force-learned`, so every Data target ends in `learnt`; the topic is not reopened.
- Otherwise state becomes `5` or `6`, preserving parity. The forced transition uses `force-learning`, so every Data target ends in `learning`.
- `config.repass = count` is written in both cases.
- `Learned_origin`, `Learned_pending`, and `Practice_evidence` are cleared.
- T1–T10 entries for the topic are deleted.
- The topic UI is refreshed.
- The operation requires a non-empty `data` file; otherwise it exits without changing state.

### 7.4 Due/overdue promotion

At session start and when reactivating an inactive topic:

- `stts 3/4` → `7/8` when percentage >= 100.
- `stts 7/8` → `9/10` when percentage >= 150.
- `stts 7/8` not yet at 150% stays in the “To Review” list.
- `stts 9/10` remains in the “Need Review” list.
- `stts 3/4` that are already >=150% take the >=100% branch and become `7/8`; they do not jump directly to `9/10`.
- A topic with `count >= 9` is forced to `2` when opened by `topic()`; the startup scan advances review states by percentage, and mastery is consolidated when the topic is opened.
- Task mapping at session start:
  - `3/4` crossing 100% → `7/8` and T1;
  - `7/8` crossing 150% → `9/10` and T2;
  - `7/8` already at 100–149% → T3;
  - `9/10` → T4.

---

## 8. Interval and date calculations

Canonical implementation: `ifs/cmns.sh: calculate_review()`.

Inputs:

- `.conf/tpc` table `reviews`, one row with `date1..date10`.
- Dates are expected as `MM/DD/YYYY`.
- `default/sets.cfg: notice`.

Algorithm:

1. Read the ten date columns preserving empty positions.
2. Validate shape and real calendar date with `date -d`.
3. Discard invalid dates; detect gaps and non-contiguous positions.
4. Compact valid dates into `date1..dateN` when needed.
5. If all dates are empty: `count=0`, intervals/remaining/percentage=0; no repair write.
6. If dates existed but none are valid: reset `date1 = today`, `count=1`.
7. `count_date_reviews = N`.
8. `date_review = last valid date`.
9. `TM = round((today_noon - review_noon) / 86400)`, clamped at 0.
10. `interval_index = min(count, 9)`; `days_to_review = notice[interval_index]`.
11. `days_remaining = max(days_to_review - TM, 0)`.
12. `days_to_review_porcent = 100 * TM / days_to_review`.

Robustness rules:

- No division by zero.
- No `date -d` abort on invalid dates.
- Future dates do not produce negative elapsed time.
- `count >= 10` uses the final interval (`notice[9] = 60`) instead of an out-of-range array item.
- Noon anchoring plus nearest-day rounding absorbs DST transitions.
- Valid historical dates are preserved when only trailing entries are corrupt.
- Invalid intermediate entries are removed and the remaining dates are compacted.

Exports:

```text
count_date_reviews
TM
days_to_review
days_remaining
days_to_review_porcent
date_review
```

Implementation details and limitations:

- The function returns the percentage as its shell exit status. Values above 255 wrap according to POSIX shell status rules; no current caller uses the return value.
- When several rows exist in `reviews`, the first row (`min(rowid)`) is authoritative. Compaction and all-invalid repair update only that row; extra rows are left for `check_index` repair.
- When `count=0`, the temporal values are zero. The UI can therefore display `Next review: 0 days left (0-day interval)` if it reaches that branch; this is a presentation limitation, not a scheduling rule.
- Invalid interval configuration returns 1 without dividing by zero.

---

## 9. Progression and mastery

- Review count drives Fresh/Familiar/Mastered.
- Operational state drives the UI and task lists.
- A topic can have `count=9` and be classified Mastered while its operational state is still waiting for the final transition; opening the topic then forces `stts=2`.
- `mark_as_learned` on `count > 8` sets mastered directly.
- `mark_to_learn` on `count >= 9` sets mastered, moves all Data to `learnt`, and does not reopen the topic.
- `repass > 8` in `tpc.sh` also forces mastered.
- Mastered topics are excluded from Play/To-Practice tasks through T10.

---

## 10. History and persistence

### Per-topic files

- `$DC_tlt/stts`: one integer.
- `$DC_tlt/stts.bk`: prior state for inactive topics.
- `$DC_tlt/data`: flat note lines.
- `$DC_tlt/index`: display artifact rebuilt by `colorize`.
- `$DC_tlt/practice/log1..log3`, evidence, origins, pending.

### Per-topic SQLite `$DC_tlt/tpc`

- `reviews(date1..date10)` — one row.
- `learning(list)`, `learnt(list)` — topic review membership.
- `words(list)`, `sentences(list)`, `marks(list)` — derived/type lists.
- `Data(...)` — structured note store.
- `config(... repass ...)` — `repass` is a review-count latch, not an interval.
- `id(... stts ...)` — metadata copy; repaired with the correct 18-column mapping.
- `Pract1..Pract5`, practice evidence/origin/pending — practice integration.

### Shared language DB `shrdb`

- `topics`, `T1..T10`.
- T1–T4 and T7 are cleared and rebuilt at session start.
- T5/T6 are cleared and rebuilt by `update_lists.sh`.
- `mark_as_learned*`, `mark_to_learn` and `restart_topic` delete the topic from all T1–T10.
- T8 is inserted/removed by practice completion.
- T10 is the mastered-exclusion list; exact-name matching is used.
- T9 is reserved; no producer/consumer currently exists.

### Repair policy in `check_index`

- Missing/invalid state is resolved from `stts.bk` or set to `1`, written back, and marked for index rebuild.
- Review-state matching uses exact values `3|4|7|8|9|10`, never substring matching that would also match `13/14`.
- Review-table repair preserves all ten date columns.
- Restore maps `stts=2` to `learnt`; review states to `learnt`; learning/reopened states to `learning`.
- Config repair keeps the first existing row if duplicates exist; inserts defaults only when the table is empty.
- `id` repair uses the explicit 18-column list including `stts`.
- The 200-item cap in `_restore` is the established data-file limit.

---

## 11. Relationship with practice

- Practice selects notes from topic lists according to state.
- `log1` is the index/list participation log; `log2` and `log3` record deeper practice/failures.
- `Practice_evidence` and `Learned_origin/pending` record the basis for automatic/manual promotion.
- `update_lists.sh` computes T5/T6 for reopened topics:
  - non-empty `log2`/`log3` → T6 (Back to Practice);
  - otherwise, all three logs older than 10 days → T5 (To Practice). `log1` content does not block T5; the T6 branch already excludes non-empty `log2`/`log3`.
- Auto-promotion applies to `stts` `1/5/6`, not to mastered `stts=2`.
- Exact auto-promotion criteria:
  - every note in `learning` must be non-manual;
  - word notes need `Practice_evidence` in at least `practice_word_threshold` distinct modalities with `last_result='easy'`;
  - sentence notes need at least `practice_sentence_sessions` easy sessions;
  - the note must be present in `log1` and absent from `log2`/`log3`;
  - `learn_count == len_auto` and `item_count > 0`.
- Because of the last condition, a `1/5/6` topic with no learning notes and non-empty data is promoted vacuously. This is preserved behaviour.
- Auto-promotion is launched asynchronously; the final task refresh is performed by `mark_as_learned_ok` and, after the consolidation change, `update_lists.sh` also refreshes tasks.
- `restart_topic` wipes the practice directory and evidence/origin/pending.

---

## 12. Modifications, interruptions, and restarts

### Adding or editing content

- Adding notes does not change `stts` by itself.
- New notes enter `learning`; when a waiting/ready topic has learning content, the UI shows the “new notes added” path.
- Editing/renaming uses identity-preserving operations; review history is not reset.
- Deleting notes removes their evidence/origin where applicable.

### Interruptions

- `main.sh: topic()` re-reads `stts` after the notebook closes. If a review action changed it, the UI re-renders in the same process.
- `dialog_1` “Not Yet” skips `mark_to_learn` but continues to the status screen; it does not force a review.
- Inactive topics are excluded from startup scanning and reactivated through `stts.bk`.

### Restart

`restart_topic`:

- sets `stts=1`;
- clears `reviews`, `learning`, `learnt`;
- clears evidence, origin, pending;
- writes `repass=0`;
- clears T1–T10 for the topic;
- returns all Data notes to `learning`;
- wipes the practice directory;
- regenerates index and `$DT/tasks` (the latter via `update_tasks.sh`).


---

## 13. Edge cases and special rules

- **Empty review row:** count 0; no repair write.
- **All review dates invalid:** one reset to today as `date1`; count 1.
- **Some invalid dates:** invalid entries dropped; valid entries compacted.
- **Holes in review positions:** compacted to `date1..dateN`.
- **Future review date:** elapsed time clamped to 0.
- **`count >= 10`:** uses the final interval `notice[9]`; no array error.
- **`stts=0/12`:** inactive; `stts.bk` restores prior state.
- **`stts=13`:** repair sentinel; resolved and persisted.
- **`stts=14`:** legacy active; accepted by `tpc.sh`.
- **`stts=11`:** add-on state, not a normal topic tracking state.
- **T7:** based on `.conf` directory mtime > 20 days, not review date.
- **T5/T6:** based on practice log presence/age, not review interval. T5 requires old log mtimes and no non-empty `log2/log3`; `log1` may contain entries.
- **Non-numeric `stts` in startup scan:** treated as `1` in memory; it is not persisted by `main.sh`. `check_index` performs the durable repair.
- **Several `reviews` rows:** `calculate_review` uses the first row by `min(rowid)` and updates only that row; `check_index` repairs the table to one row.
- **`count=0` next-review display:** zero temporal values can render as `0 days left (0-day interval)`.
- **T9:** reserved/dead in current implementation.
- **`Second reminder to review`:** label exists at index 10 but the current cap of 9 makes it unreachable; reserved. It is not the name of `stts 9/10`; those show `Ready for the Nth review` / statistics `Review reminder`.
- **`date9` finalization:** overwritten with the mastery date when count > 8; `date10` is unused by normal transitions.
- **200-item limit:** established hard cap for data/restore.
- **Config duplicates:** first row preserved; defaults inserted only if empty.
- **`id` repair:** explicit 18 columns; `stts` is preserved.

---

## 14. Logic and UI correspondence

| `stts` | Status area | Level | Action button | Screen |
|---|---|---|---|---|
| 1 | `Learning`, `Reviewing for the Nth time`, `Final review` | Fresh/Familiar/Mastered | `Mark as Learned` when count 0; `Finalize Review` otherwise | `notebook_1` |
| 2 | no status line | `Mastered Topic` | none | `notebook_3` |
| 3/4 | `Not reviewed yet`, `Waiting for the Nth review` | Fresh/Familiar/Mastered | `Review` when count 0; `Review Again` otherwise | `notebook_2` |
| 5/6 | same as state 1 | Fresh/Familiar/Mastered | `Finalize Review` | `notebook_1` |
| 7–10 | `Not reviewed yet`, `Ready for the Nth review`, `Ready for the final review` | Fresh/Familiar/Mastered | `Review Again` | `notebook_2` |

Notes:

- `Review Again` replaces the old `Back to Review` label because the action reopens the review/learning cycle rather than navigating back.
- `Not reviewed yet` gives a meaningful value when the count is 0 in waiting/ready states.
- `Next review: %d day(s) left (%d-day interval)` distinguishes remaining time from interval length.
- Schedule legend `Fresh`, `Familiar`, `Mastered` is now translatable through `gettext`.
- The level label now distinguishes `Inactive Topic` for `stts=0/12`; unknown/unclassified states do not fall back to `Fresh Topic`.
- Task labels:
  - T1/T3: `To Review:`;
  - T2/T4: `[!] To Review:`;
  - T5: `To Practice:`;
  - T6: `Back to Practice:`;
  - T7: `Finalize Review:`;
  - T8: `Resume Practice:`.
- Stats current-status buckets: `Learning`, `Learned`, `Reviewing`, `Review reminder`, `Inactive`.
- Stats stage chart: `Fresh`, `Familiar`, `Mastered`.
- `stts=2` (mastered) is computed as `f5` but is not part of the five-column current-status chart; mastery is represented in the stages chart.
- `stts 9/10` display `Ready for…` labels in the topic UI and map to `Review reminder` in statistics; `Second reminder to review` is reserved and not shown.

---

## 15. Tests and verified guarantees

New tests added during consolidation:

| Suite | Coverage | Result |
|---|---|---|
| `tests/test_review_engine.sh` | Temporal rules, invalid dates, gaps, future dates, count 10, DST, repair persistence, `stts=2` restore, `stts=13`, config duplicates, T1–T4/T7 helpers, multiple review rows, UI labels. | **36 PASS / 0 FAIL** |
| `tests/test_review_transitions.sh` | First review, odd/even tracks, Fresh→Familiar shift, final review, mastery, Review Again, `count>=9` mastery, T-list cleanup. | **8 PASS / 0 FAIL** |
| `tests/test_review_restart_tasks.sh` | `restart_topic`: state, learning/learnt, T1–T10 cleanup, real `$DT/tasks` regeneration. | **6 PASS / 0 FAIL** |
| `tests/test_review_tasks_exact.sh` | T10 exact-name matching with substrings/metacharacters; mastered-topic auto-promotion protection. | **4 PASS / 0 FAIL** |

Existing suites re-run and passing:

| Suite | Result |
|---|---|
| `test_automark.sh` | 38 PASS / 0 FAIL |
| `test_learned_to_learning.sh` | 11 PASS / 0 FAIL |
| `test_stage3_persistence.sh` | 22 PASS / 0 FAIL |
| `test_consolidation_integrity.sh` | 32 PASS / 0 FAIL |
| `test_tasks_groups.sh` | 16 PASS / 0 FAIL |
| `test_stage3_stats.sh` | 11 PASS / 0 FAIL |
| `test_stats_topic_distribution.sh` | 15 PASS / 0 FAIL |
| `test_stats_nav.sh` | 82 PASS / 0 FAIL |
| `test_panel_stats.sh` | 70 PASS / 0 FAIL |
| `test_stage2_ui.sh` | 52 PASS / 0 FAIL |

**Total executed at closure: 403 PASS / 0 FAIL.**

Verified guarantees:

- No fatal abort on invalid review dates.
- No division by zero on an empty review history.
- No stale temporal values when count is 0.
- Review-date gaps are compacted.
- Future dates cannot produce negative remaining/percentage values.
- `count >= 10` does not index outside `notice`.
- DST spring-forward is rounded correctly (R15).
- Repair of `stts=2` restores notes to `learnt` (R14).
- `stts=13` resolved from `stts.bk` is persisted (R14).
- Duplicate config repair preserves the first row (R14).
- Repairs preserve `date9/date10` and `id.stts` (R12).
- T1–T4 and T7 derivation rules are exercised through helpers (R16).
- Multiple `reviews` rows: only the authoritative first row is compacted (R17).
- `mark_to_learn` on `count>=9` leaves `stts=2`, `learning=0`, `learnt>0` (T8).
- `Review Again` clears T-list entries (T7).
- `restart_topic` clears T1–T10 and regenerates real `$DT/tasks` (RT1).
- T10 uses exact names, including substring/metacharacter cases (X1–X3).
- Mastered topics are not vacuously auto-promoted and retain T10 (X4).
- New UI labels match the implemented actions and terminology.

Remaining test gap:

- The `dialog_1` “Not Yet” interaction in `main.sh` is code-inspected but not covered by an automated UI test. Its intended behavior is documented in §12.

---

## 16. Pending decisions and known limitations

These are documented as current behaviour or reserved design, not silently changed:

1. **`date10` / final date semantics.** Normal transitions never write `date10`; mastery rewrites `date9`. Changing this would alter historical semantics and requires explicit product approval.
2. **`Second reminder to review`.** Present at index 10 but unreachable while `count_date_reviews` is capped at 9. It is reserved and is not the UI name of `stts 9/10`.
3. **T9.** Created in the shared schema but unused. Kept as reserved.
4. **`Finalize Review` naming.** The action finalizes the current review session and records the next review; it does not always finalize the whole topic. The label is retained because it is established in tasks and UI.
5. **Current-status chart and mastered topics.** `stts=2` is computed but not shown in the five-column current-status chart; mastery appears in the Fresh/Familiar/Mastered stages chart.
6. **Async auto-promotion.** `update_lists.sh` launches `mark_as_learned_ok` in the background. The final task refresh is eventually consistent.
7. **T1/T2 visual distinction.** T1/T3 share `To Review:` and T2/T4 share `[!] To Review:`. The “new vs continuing” distinction is internal to the task lists.
8. **Qt port.** The Qt implementation documents the same domain in `idiomindQt/docs/`; this canonical document describes the Bash engine in `Dev/`. Changes here do not automatically change the Qt port.
9. **Localization catalogs.** The new English labels (`Review Again`, `Not reviewed yet`, `Next review: … (%d-day interval)`) use `gettext`, but the existing `.po/.pot` catalogs are stale and fall back to English until regenerated/translated.

Decisions 1, 2, 3, 4, 5, 7 and 8 are product/UI/scope decisions. Decisions 6 and 9 are technical.

---

## 17. Canonical implementation anchors

- State and review transitions: `mngr.sh: mark_as_learned_topic`, `mark_as_learned_topic_ok`, `mark_to_learn_topic`.
- Temporal calculation: `ifs/cmns.sh: calculate_review`.
- Level classification: `ifs/cmns.sh: topic_level_from_values`.
- Promotion/task rules: `ifs/cmns.sh: review_promotion_for_state`.
- T7 rule: `ifs/cmns.sh: review_finalize_due`.
- Startup promotion: `main.sh: new_session()`.
- Repairs: `ifs/tls.sh: check_index()` and `_restore()`.
- Task derivation: `ifs/extensions/start/update_tasks.sh`.
- Batch maintenance: `ifs/extensions/start/update_lists.sh`.
- UI mapping: `main.sh: topic()` and `gui/topic.sh`.
- Consolidated tests: `tests/test_review_engine.sh`, `tests/test_review_transitions.sh`, `tests/test_review_restart_tasks.sh`, `tests/test_review_tasks_exact.sh`.

This document is the canonical reference for the Bash learning-tracking and spaced-review subsystem.
