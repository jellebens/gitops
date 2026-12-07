# Post-incident review — critical_load forecast poisoned by garbled Bluetti AC-out readings (no card yet)

**Date:** 2026-12-03 → 2026-12-07 · **Severity:** medium
· **Status:** mitigated · **Format:** blameless SRE-style postmortem with an A3-style summary box.

---

## A3 summary (one-box view)

| | |
|---|---|
| **Background** | lar plans the tervuren battery each 15 min with an LP whose hard limits include the 2.2 kW grid-import cap. The load side of the LP is the `critical_load` forecast, trained every 6 h on hourly `jupiter_load_history.kwh`, which reporting-service integrates from lar's 60 s `jupiter_state.house_load_w` samples (the Bluetti AC-out power). Per ADR-0029, lar still acts on a non-Optimal plan and `JupiterLarPlanNotOptimal` fires. |
| **Problem** | From 2026-12-03 21:45 local every lar plan was `Infeasible` with costs around €2.2M, and lar acted on those plans (e.g. full 3.84 kW discharges at ~21 % SoC). |
| **Direct cause** | 17 hourly `jupiter_load_history` rows held absurd values (up to ~571,740 kWh). The hour-of-day model spread them across 18 of 24 forecast hours, so forecast load exceeded the import cap and the LP had no feasible solution. |
| **Root cause** | Since ~2026-12-02 the Bluetti AC-out sensor on vesta reports mostly zeros plus garbled values of 58M–3.21G W (below 2³², consistent with a misdecoded uint32). No stage rejects physically impossible load: lar's `house_load_kw` only drops placeholders and negatives, reporting's point-sample integration passes them through, and the trainer's quality mask catches zero/flat/carried hours but not outliers. |
| **Countermeasures** | Stopgap: (1) deleted the 54 garbled blocks (919 samples) from `jupiter_state` and re-wrote every other field at those timestamps; (2) deleted the 17 corrupt hourly rows; (3) retrained `forecast-train` by hand; (4) suspended the `forecast-train` CronJob (this PR) so the clean artifact stays in service. Permanent: outlier guards in lar, reporting and the trainer (jupiter repo). |
| **Verification** | 2026-12-07 08:00 local: first `status=Optimal` plan since 12-03 (charge 1.87 kW, lar applied CHARGING). Retrained forecast max 0.705 kWh/h, 15.7 kWh over 36 h. No `kwh > 10` rows remain. |
| **Follow-up** | Ship the jupiter outlier guard, then un-suspend the trainer. Owner: diagnose the Bluetti AC-out sensor on vesta. |

---

## Impact

- ~3.5 days (12-03 21:45 → 12-07 08:00 local) of plans built on a nonsense forecast; battery dispatch during that window was not optimized and partly harmful (deep discharges toward the soft reserve at low SoC). Euro impact not yet quantified.
- `critical_load` forecast unusable for the same window.
- **Safety exposure:** none. SoC hard bounds (`soc_min_pct` 10) stayed in force in the LP and in the inverter.

## Timeline (2026-12, local = UTC+1)

| Time | Event |
|---|---|
| 12-02 | Bluetti AC-out readings start degrading: 28 % zeros (was 0–6 %). |
| 12-03 | Garbled > 5000 W values appear (6–22 % of samples per day from here), each frozen for a full 15-min lar cycle. |
| 12-03 18:00 | First corrupt hourly `jupiter_load_history` row. |
| 12-03 21:45 | First Infeasible lar plan after a retrain; `JupiterLarPlanNotOptimal` fires and stays firing. |
| 12-07 ~07:30 | Owner asks to check the plan; infeasibility found and traced to the forecast, then to the raw sensor data. |
| 12-07 ~07:45 | Owner-approved InfluxDB repair applied (blocks deleted, other fields restored, 17 hours deleted). |
| 12-07 07:45 | Manual retrain `forecast-train-repair-1207` completes (593 clean rows). |
| 12-07 08:00 | First Optimal plan since 12-03; lar charging. |
| 12-07 | Trainer suspended via this change pending the guard. |

## Causal chain (5-whys)

1. **Why were plans Infeasible?** Forecast load in most hours exceeded the 2.2 kW grid-import hard cap.
2. **Why was the forecast so large?** The trainer learned from 17 hourly rows of up to ~571,740 kWh; the hour-of-day model spread them across 18 hours.
3. **Why were those rows in `jupiter_load_history`?** reporting integrates the LOCF `house_load_w` sample at each hour start × 1 h; a garbled sample on an hour boundary became that hour's kWh.
4. **Why were garbled samples recorded?** lar's `house_load_kw` accepts any non-negative, non-placeholder value; the Bluetti integration started emitting misdecoded uint32 values around 12-02.
5. **Why did nothing downstream reject them?** No stage bounds load by the physical maximum of the site (the Apex 300 AC output is a few kW).

**Aggravating factor:** ADR-0029 keeps acting on non-Optimal plans, so the infeasible solver output drove real setpoints for 3.5 days. The alert fired but nobody looked until the owner asked.

## Resolution — what was deployed

1. InfluxDB repair (bucket `zeus`, owner-approved, run once by hand). Backup of the original garbled samples: an export taken before the repair (not committed; the values are listed as the `house_load_w > 5000` samples since 12-02).
2. Manual retrain of `forecast-train`.
3. `forecast.trainer.suspend: true` in `.config/lab/jupiter-central.yaml` (stopgap). The served artifact is 168 h deep, so it remains usable; expect `JupiterForecastArtifactStale` after ~24 h paused.

Reverted: nothing.

## What went well / what went poorly (blameless)

**Well:** `JupiterLarPlanNotOptimal` fired at the first bad plan, and the plan log (`status=`, `cost=`) made the infeasibility obvious. The raw 60 s samples were intact, so the hourly series could be rebuilt by deleting the bad samples and letting reporting re-integrate.

**Poorly — lessons:**
- **L1:** A garbled sensor value flowed through three services unchallenged. *Every stage that turns a raw reading into a decision input bounds it by physics, not just by "non-negative".*
- **L2:** A firing control-path alert went unattended for 3.5 days. *An alert on a live control path that stays firing for hours needs an escalation route, not only a dashboard.*
- **L3:** A model that pools by hour of day lets a single outlier contaminate many forecast hours. *Training targets need an outlier mask before aggregation.*

## Action items

- [x] Repair InfluxDB data and retrain (2026-12-07).
- [x] Suspend `forecast-train` until the guard ships (this PR).
- [x] Outlier guard in lar `house_load_kw`, reporting `load_history` and the trainer (jupiter #161, released in v0.22.3).
- [x] Release the guard, then set `forecast.trainer.suspend: false` (2026-12-07).
- [ ] Diagnose the Bluetti AC-out sensor on vesta (owner).
- [ ] Check whether the garbled readings also triggered the peak-load responder.
- [ ] Revisit ADR-0029 (act on Infeasible) — owner decision.

## References

gitops #610, #611 (pause), the v0.22.3 deploy · jupiter #161 (guard), #163 (release v0.22.3) · related: [2026-10-31 Bluetti feed blackout](2026-10-31-bluetti-feed-blackout-33h-and-uncontrolled-drain.md), [2026-08-31 Bluetti staleness deadlock](2026-08-31-bluetti-staleness-deadlock.md) · ADR-0029 (jupiter).
