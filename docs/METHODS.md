# Methods: what each number is, where it comes from, what it isn't

Every score here is an **estimate** built from public formulas. None of them is WHOOP's score, and none has been validated against your own data.

## Sources

| Source | Licence | Used for |
| --- | --- | --- |
| `majcheradam/whoop-formulas`: `constants.json`, `formulas.py`, README | MIT | Strain, recovery, sleep performance, sleep need, sleep debt, HR zones. Constants and formula shapes are taken from it and checked against its own worked examples |
| Tanaka, Monahan & Seals (2001), "Age-predicted maximal heart rate revisited" | Published paper | Max HR default: 208 − 0.7 × age |
| Lipponen & Tarvainen (2019), beat-classification artefact correction | Published paper | Basis for the simplified beat cleaning in `signal.js` (a simplified version, not the full algorithm) |
| Banister impulse-response, exponentially weighted 7-day and 42-day loads | Published convention | ATL, CTL and TSB in `formulas.js` |
| `OpenStrap/analytics` (AGPL-3.0), `NoopApp/noop` (PolyForm Noncommercial) | Read for ideas only | No code copied |

## Metric by metric

### Max heart rate and zones
- Max HR = 208 − 0.7 × age (Tanaka et al., 2001). Override it in settings if you know your real max. The upstream repo's fitted default is 194, which is one wearer's value and not used here.
- Zones start at 40, 60, 70, 80 and 90 % of heart-rate reserve, where reserve = max − resting. Resting = mean of the previous 28 nights' resting HR.
- **Approximation:** the resting HR is the lowest 10 % of heart-rate values during sleep. That is my choice, not from the upstream repo.

### Strain (0 to 21)
- Per minute: intensity x = (HR − resting) / (max − resting), clipped to [−0.29, 1.1].
- Load = sum of exp(5.991 (x − 0.5)) × gate(x), where the gate is a soft step centred at 0.31265 (softness 0.015). Low-intensity minutes add almost nothing.
- Strain = 3.7566 + 8.5312 × ln(1 + 0.010644 × load), clamped to 0 to 21.
- **Note:** this curve gives 3.76 when a day has no load, so a sedentary day never scores 0. That is how the published fit behaves. If you decide it should be 0, change `K.strain.floor` in `formulas.js` and say so in your own notes.

### Sleep detection (ours)
- Window: 16:00 the evening before to 14:00 on the day.
- A minute is a sleep candidate if its HR is at or below 90 % of the window's median HR and no motion was seen.
- Candidates separated by up to 15 minutes form a segment. The longest segment of at least 3 hours that ends between 03:00 and 14:00 is the main sleep.
- Efficiency = asleep minutes / time in bed. Asleep minutes = candidate minutes.
- **Limits:** no sleep stages. Motion is only used if the ring sends it. Without motion, detection depends on heart rate alone and is less reliable. Naps are ignored.

### Nightly HRV (RMSSD)
- Beat-to-beat intervals are cleaned: values outside 300 to 2000 ms are dropped, and so is any beat more than 20 % away from the previous accepted beat. After three rejections in a row the new rhythm is accepted.
- RMSSD = sqrt(mean of squared successive differences), over the sleep segment. It is only reported with at least 100 differences.
- The live view's "about 2 min" RMSSD uses the last 120 beats.

### Recovery (0 to 100)
- Inputs: tonight's RMSSD. Medians of ln(HRV) over the previous 7 and 30 nights (tonight excluded). Standard deviation of ln(HRV) over the previous 30 nights, with a floor of 0.001. Tonight's sleep performance and consistency.
- Calculated with the upstream constants. Needs at least 10 earlier nights with HRV, otherwise the app shows "calibrating (n of 10 nights)".
- Check: the README's worked examples (HRV 55 → 80, 50 → 67, 45 → 54) come out at 80.5, 67.5 and 53.9. The README rounds its constants, so these are within one unit.

### Sleep performance (0 to 100)
- share = min(asleep / need, 1). Score = 70.96 / (1 + e^(−8.35 (share − 0.4486))) + 0.1911 × consistency + 0.3734 × efficiency − 33.75, clamped to 0 to 100. Consistency of 0 or missing counts as 80.

### Sleep need (minutes)
- need = 469.77 − 0.008665 × days since 5 May 2025 + 9.5709 × s^−0.2816 × e^(0.15624 s) + debt − naps, where s = yesterday's strain (at least 0.1).
- The baseline drifts down slowly with the date, as upstream's fitted formula does.

### Sleep debt
- Debt = floor(k × (last night's need − last night's asleep)), capped at 127.8 minutes. k = 9/14 if last night's performance was above 74 %, otherwise 1/2.

**Observation to check against real data.** Debt is computed from the previous night's *need*, and that need already includes the previous debt. So a person who sleeps less than their need keeps raising it until it hits the cap. The synthetic demo (about 7 hours asleep) shows this: average need is about 10.3 hours. Upstream's fitted model may behave the same way on its wearer's data. I have not tested that, and I have not changed it.

### Sleep consistency (ours, approximate)
- Compares tonight's bedtime with the three nights before. Score = 100 − (standard deviation of bedtimes in minutes) / 3, clamped to 0 to 100. Falls back to 80 with fewer than three nights.
- Upstream takes consistency as an input and does not define how to compute it. WHOOP's actual definition is different.

### Training load (ours, convention-based)
- Daily load = the cardiovascular load above. ATL uses a 7-day smoothing constant, CTL a 42-day constant, both as exponentially weighted averages. TSB = CTL − ATL on the same day.
- These are standard in endurance training, but the units here are the strain load, not TRIMP. Treat the values as relative.

### Day boundaries
- A "day" is the local calendar day. Upstream's "cycle" runs from falling asleep to falling asleep. Strain and sleep therefore align slightly differently from WHOOP's.

## What is validated, and what isn't

- **Validated here:** the formulas reproduce the upstream README's worked examples (within rounding), the parsers decode the standard Heart Rate format, and the pipeline runs end to end on synthetic data.
- **Not validated:** any score against WHOOP's own numbers or your data. The constants were fitted to one wearer. The sleep detector has not been checked against a sleep study or against WHOOP's sleep windows.
- **Not implemented:** sleep stages, respiratory rate, SpO2, skin temperature, steps, calories and workout detection.
