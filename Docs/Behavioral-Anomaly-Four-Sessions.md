# Behavioral anomaly detection across four banking sessions

**What happens if someone else signs in, or takes the phone after sign-in?**

In the third session, the most useful evidence comes from how the customer handled the phone on previous visits. In the fourth, the detector can also compare the new holder with the customer’s first two minutes of use. **Neither scenario guarantees detection.** The detector measures changes in behavior. It cannot identify the person holding the phone.

**What the demo does today.** Cross-login comparison and shadow mode are both enabled. A High result appears in the risk assessment. The demo allows the simulated payment or transfer without an authentication prompt.

## The four sessions at a glance

User A is the genuine customer. User B is a different person using A’s banking account on the same phone. We assume a fresh installation, the same model version throughout, a sign-out between sessions, sufficient usable readings, and no successful step-up resets. Times and scores are illustrative.

| Session | Who uses the phone | Historical samples per eligible channel at sign-in | Comparisons available after warm-up | Illustrative result | Samples after sign-out |
|---|---|---:|---|---|---|
| 1 | A for five minutes | 0 | Recent behavior and a new motion anchor | Low throughout | 1 |
| 2 | A for five minutes | 1 | Recent behavior and a new motion anchor | Low throughout | 2 |
| 3 | B signs in as A | 2 | Recent behavior, B’s new motion anchor and A’s stored history | Medium, then potentially High | 2 if a scheduled window reaches Medium or High |
| 4 | A for two minutes, then B | 2 | Recent behavior, A’s motion anchor and A’s stored history | Low, then potentially Medium or High | 2 if a scheduled window reaches Medium or High |

The fourth row assumes session 3 did not enroll B. If B uses a different account key, the package loads that account’s profile instead. The [demo app](../BankingProject/DemoBank.swift) uses the same fictional user key, `canyon-demo-alex`, for every sign-in.

## 1. First login — A uses the phone for five minutes

### At sign-in

There is no saved handling profile or calibration history. The engine loads the bundled Chronos model, starts the sensors and schedules its first periodic assessment. The demo requests a login check as soon as the engine is running.

```swift
let login = await engine.assessNow(for: .login)
```

At that instant there are usually too few observations to score. **No signal means insufficient evidence.** It does not mean Low risk or a verified identity.

### What the app observes

These examples illustrate two different handling styles. They are not measured customer data or fixed fraud thresholds. The package receives angles in radians. The table uses degrees for readability.

| Channel | A, example | B, example used later | Default weight |
|---|---|---|---:|
| Acceleration magnitude | Gentle movement | Frequent jolts | 20% |
| Rotation rate magnitude | Little rotation | Frequent rotation | 20% |
| Pitch | 45° | 75° | 15% |
| Roll | Tilted right | Tilted left | 15% |
| Swipe velocity | 350 points/s | 850 points/s | 15% |
| Inter-tap interval | 0.70 s | 0.25 s | 15% |

The app collects motion at 25 Hz. Touch measurements arrive when the customer interacts. The package uses log-transformed swipe speeds and tap intervals. It briefly uses finger positions to calculate distance and does not save those positions. If some channels cannot be scored, the available weights are normalized.

### What happens during the five minutes

A **window score** is a number from 0 to 1 describing how much the observed behavior differs from forecasts across the available channels at one evaluation point. A **batch** groups multiple windows into a single model call.

| Time | Scheduled batches completed | Approximate total clean windows | What changes |
|---|---:|---:|---|
| 0:00 | 0 | 0 | Collection starts. No historical comparison yet. |
| 0:30 | 1 | 3 | The detector normally evaluates slices ending near 0:10, 0:20 and 0:30. The first usable motion context supplies a reference called the session anchor. |
| 1:00 | 2 | 6 | The session can contribute a profile sample if it remains eligible. |
| 1:30 | 3 | 9 | A’s current handling continues to be compared with recent behavior and the anchor. |
| 2:00 | 4 | 12 | The session has enough clean observations to qualify, but later risk can still disqualify it. |
| 3:00 | 6 | 18 | Monitoring continues. |
| 4:00 | 8 | 24 | Monitoring continues. |
| 5:00 | 10 | 30 | On sign-out the engine saves eligible data and stops the sensors. |

Counts assume all scheduled slices are usable and Low. Timing can drift. Signing out just before the final batch could leave only 27 windows. Payment and transfer checks do not increase the clean count.

### What gets saved

For each eligible channel, the app retains the latest qualifying context sequence from the session. It does not save the whole five-minute recording. **A1** means the sample from A’s first session for that channel.

```text
Device Keychain · A’s account
├── UserBaseline
│   ├── sessionCount = 1
│   └── windowScores ≈ 30 low-risk scores
└── HandlingProfile
    ├── accelerationMagnitude   [A1]
    ├── rotationRateMagnitude   [A1]
    ├── pitch                   [A1]
    ├── roll                    [A1]
    ├── swipeVelocity           [A1] if enough swipes were measured
    └── interTapInterval        [A1] if enough taps were measured
```

**Eligibility and saving are different events.** Six clean windows make the session eligible. The engine saves on sign-out, on backgrounding, and after every 12 successful scheduled batches. Repeated saves during one session do not add multiple samples from that session.

[AnomalyPipeline.swift, lines 116–124](../LocalPackages/WFBehaviouralAnomaly/Sources/WFBehaviouralAnomaly/common/AnomalyPipeline.swift#L116)

```swift
func profileForSaving() -> HandlingProfile? {
  guard var result = profile, !tainted, clean >= c.minimumProfileSessionWindows else {
    return profile
  }
  for (channel, context) in candidates {
    result.enroll(context, channel: channel, cap: c.maxProfileSamplesPerChannel)
  }
  return result
}
```

## 2. Second login — A uses the phone for another five minutes

The app loads A1, clears the previous session’s live risk state and establishes a new motion anchor. The same five-minute timeline applies. A1 alone is insufficient for historical comparison.

[AnomalyPipeline.swift, lines 152–158](../LocalPackages/WFBehaviouralAnomaly/Sources/WFBehaviouralAnomaly/common/AnomalyPipeline.swift#L152)

```swift
append(raw, .recent)
if let anchor = references[channel] { append(anchor, .anchor) }
if let enrolled = profile?.contexts(channel, limit: c.contextLength),
  enrolled.count >= c.minimumProfileSamples
{
  for (index, sample) in enrolled.enumerated() { append(sample, .enrolled(index)) }
}
```

The key condition is `enrolled.count >= c.minimumProfileSamples`. During session 2, `1 >= 2` is false. The current session cannot count itself as its own historical reference.

If A completes a second clean session, the engine saves A2. The profile now contains the following information for channels with sufficient observations.

```text
UserBaseline.sessionCount = 2
UserBaseline.windowScores ≈ 60
HandlingProfile
    accelerationMagnitude   [A1, A2]
    rotationRateMagnitude   [A1, A2]
    pitch                   [A1, A2]
    roll                    [A1, A2]
    swipeVelocity           [A1, A2] if both sessions qualified
    interTapInterval        [A1, A2] if both sessions qualified
```

**Historical comparison can begin on the third login.** If A rarely swiped, motion comparison may be ready while swipe comparison is still unavailable.

### Two kinds of learning

| Mechanism | What it learns | When it becomes available |
|---|---|---|
| Handling profile | Sequences of past motion and touch measurements used as forecast contexts | Two enrolled samples for the individual channel. Keep at most three. |
| Personalized risk thresholds | User-specific limits derived from previous Low-risk scores | At least five sessions **and** 60 stored low-risk scores. |

Completing 60 clean windows in two sessions satisfies only the score-count requirement. All four sessions in this example still use the default Medium threshold of 0.40 and High threshold of 0.60. Chronos model weights remain fixed.

## 3. Third login — B signs in using A’s account

### Why this case is difficult

B passes the host app’s login process. The account key still points to A’s profile. The immediate login assessment usually lacks fresh readings. Historical data provides a reference, but the detector still needs current behavior to compare with it.

```text
Reference used for the forecast       Observed behavior       Possible result
Recent movements from B            →  B’s next movements   →  Small difference
New session motion anchor from B   →  B’s next movements   →  Small difference
A’s saved contexts A1 and A2       →  B’s current behavior →  Large difference
```

B could appear consistent when compared with B’s own recent behavior. A’s saved samples supply an independent comparison.

### How the historical comparison works

1. For each channel, split the readings into earlier context and recent observations held back for comparison.
2. Run Chronos on the recent context, an available motion anchor and each qualifying historical sample. Compare each forecast with the same held-out observations.
3. Among the historical samples, keep the **lowest** anomaly score. This gives B’s current behavior the benefit of whichever of A’s previous sessions it matches best.
4. For each channel, take the **highest** score among recent behavior, the available anchor and that closest historical match.
5. Combine the channel scores using their weights, smooth the result and assign a risk level.

[AnomalyPipeline.swift, lines 280–291](../LocalPackages/WFBehaviouralAnomaly/Sources/WFBehaviouralAnomaly/common/AnomalyPipeline.swift#L280)

```swift
  switch w.reference {
  case .recent:
    recent[ch] = score
    if !checkpoint { scored[ch] = w.time }
  case .anchor: anchor[ch] = score
  case .enrolled: if score.score < (closest[ch]?.score ?? .infinity) { closest[ch] = score }
  }
}
let scores = SensorChannel.allCases.compactMap { ch -> ChannelScore? in
  guard let local = recent[ch] else { return nil }
  return [local, anchor[ch], closest[ch]].compactMap { $0 }.max { $0.score < $1.score }
}
```

### Worked example using all six channels

| Channel | Recent | Anchor | A1 | A2 | Closest historical match | Final channel score |
|---|---:|---:|---:|---:|---:|---:|
| Acceleration | 0.10 | 0.12 | 0.85 | 0.80 | 0.80 | **0.80** |
| Rotation | 0.08 | 0.15 | 0.90 | 0.88 | 0.88 | **0.88** |
| Pitch | 0.12 | 0.10 | 0.95 | 0.91 | 0.91 | **0.91** |
| Roll | 0.09 | 0.12 | 0.89 | 0.84 | 0.84 | **0.84** |
| Swipe velocity | 0.15 | — | 0.92 | 0.86 | 0.86 | **0.86** |
| Tap interval | 0.10 | — | 0.90 | 0.82 | 0.82 | **0.82** |

Touch channels have no session anchor. For pitch, the historical match is `min(0.95, 0.91) = 0.91`. The final score is `max(0.12, 0.10, 0.91) = 0.91`.

```text
Window score = 0.20 × (0.80 + 0.88)
             + 0.15 × (0.91 + 0.84 + 0.86 + 0.82)
             = 0.8505
```

This describes forecast error, not an 85% probability of account takeover.

### How the risk rises over time

For simplicity, assume each successive window scores 0.85. The exponentially weighted moving average (EWMA) begins at zero.

```text
New smoothed score = 0.30 × window score + 0.70 × previous smoothed score
Window 1           = 0.30 × 0.85 + 0.70 × 0     = 0.255
Window 2           = 0.30 × 0.85 + 0.70 × 0.255 = 0.4335
```

| Window | Slice ends near | Smoothed score | Risk within batch | Result visible to the app |
|---:|---|---:|---|---|
| 1 | 0:10 | 0.255 | Low | Waiting for first batch |
| 2 | 0:20 | 0.434 | Medium | Waiting for first batch |
| 3 | 0:30 | 0.558 | Medium | **Medium at about 0:30** |
| 4 | 0:40 | 0.646 | High | Waiting for second batch |
| 5 | 0:50 | 0.707 | High | Waiting for second batch |
| 6 | 1:00 | 0.750 | High | **High at about 1:00** |

To enter High, the smoothed score must reach 0.60 and at least three consecutive window scores must each reach 0.40. In this example, the consecutive condition is met on window 3, but the smoothed score is still too low. High first appears internally at window 4. The scheduled caller receives the last result in each batch.

[AnomalyScoreAggregator.swift, lines 51–70](../LocalPackages/WFBehaviouralAnomaly/Sources/WFBehaviouralAnomaly/common/AnomalyScoreAggregator.swift#L51)

```swift
smoothedScore = alpha * window + (1 - alpha) * smoothedScore
lastUpdate = time
consecutiveHighWindows = window >= thresholds.medium ? consecutiveHighWindows + 1 : 0

let next: AnomalyRiskLevel
if time < cooldownUntil {
  next = .low
} else if smoothedScore >= thresholds.high
  && consecutiveHighWindows >= consecutiveWindowsForHigh
{
  next = .high
} else if level == .high && smoothedScore >= thresholds.high - hysteresisMargin {
  next = .high
} else if smoothedScore >= thresholds.medium
  || (level != .low && smoothedScore >= thresholds.medium - hysteresisMargin)
{
  next = .medium
} else {
  next = .low
}
```

### What if B pays a bill or signs out?

When B confirms a bill payment, the app immediately calls `await engine.assessNow(for: .payment)`. It can detect a change before the next scheduled run. The exact answer depends on the usable history at that moment.

If any scheduled window reached Medium or High as in this example, the session becomes ineligible to add B’s sample. On normal sign-out the profile remains **[A1, A2]**. Low scheduled scores already recorded in the separate calibration baseline are not rolled back. If B’s behavior stays Low throughout a qualifying session, B could be enrolled. This is a limitation of behavior-based scoring.

## 4. Fourth login — A hands the phone to B after two minutes

Assume the third session was disqualified, so the stored profile is still **[A1, A2]**. A signs in again and uses the phone normally. At 2:00, just after the scheduled check, B takes the unlocked phone. The app stays in the foreground.

```text
0:00                 2:00                  2:25          2:30
  |--------------------|---------------------|-------------|
  A signs in           B takes the phone     B confirms    Scheduled
  A establishes the motion anchor             a transfer    assessment
```

### First two minutes

| Time | Approximate clean windows | Expected behavior if A remains consistent |
|---|---:|---|
| 0:30 | 3 | Recent readings, A’s new motion anchor and A’s saved references agree. Risk stays Low. |
| 1:00 | 6 | The session meets the minimum clean-window count. |
| 1:30 | 9 | The detector can refresh the anchor when the motion channel remains consistent. |
| 2:00 | 12 | The session is eligible, but a later scheduled Medium or High can still disqualify it. |

### Why three comparisons matter after the handover

| Reference | Immediately after B takes the phone | After B has held it for a while |
|---|---|---|
| Recent context | Earlier readings largely describe A. B’s new behavior may surprise the model. | Recent context gradually fills with B’s readings, so this comparison may return to Low. |
| Session anchor | The reference still describes A’s motion earlier in session 4. | A sustained mismatch can remain visible even when B’s recent behavior looks consistent. |
| Cross-login profile | B is compared with A1 and A2, separately for every eligible channel. | Both historical references remain available throughout the session. |

The first usable motion window establishes an anchor. Later refreshes require Low overall risk and an anchor score below 0.20 for that motion channel. This reduces the risk of learning a different holder, although a sufficiently similar or gradual change could still pass.

### If B does nothing sensitive

| Time | What the engine does | What the app may show |
|---|---|---|
| 2:00 | The phone changes hands. No sensor event identifies a new person. | The previous Low result. |
| 2:10 | Motion and touch samples accumulate for the next batch. | The previous scheduled result. |
| 2:20 | The recent context is adapting to B. A’s references remain available. | Still waiting for the 2:30 batch. |
| 2:30 | The scheduled evaluation normally checks slices ending around 2:10, 2:20 and 2:30. | Medium or High if the change is strong enough. |
| 3:00 | Three more slices can reinforce sustained differences. | Potentially High. |
| 4:00–5:00 | The detector continues to compare the available channels. | Risk may remain High, fall as evidence changes, or be unavailable. |

### If B confirms a transfer at 2:25

The transaction path requests a fresh assessment without waiting for 2:30. Bill Pay uses the same logic with `.payment`.

```swift
// Example host integration. The banking demo simulates verification.
let result = await engine.assessNow(for: .transfer)
if result.shouldStepUp {
    let passed = await performHostChallenge()
    engine.stepUpCompleted(success: passed)
    guard passed else { return }
}
// The host can now continue its normal transaction checks.
```

The checkpoint looks back from 2:25 to 1:25. That gives about 35 seconds with A and 25 seconds with B. Assuming complete data and a handover immediately after the 2:00 observation, the twelve evaluation points are distributed as follows.

```text
A   1:30   1:35   1:40   1:45   1:50   1:55   2:00     7 slices
B   2:05   2:10   2:15   2:20   2:25                   5 slices
```

The earlier forecast context for a slice may span the handover. A slice ending just after 2:00 does not necessarily contain only B’s data.

**Worked checkpoint example.** The checkpoint starts its own smoothed score at zero. Assume A’s seven windows each score 0.10 and B’s five each score 0.85. This deliberately simplifies the transition to illustrate the decision rule.

| Slice ends | Holder | Window score | Smoothed score | Consecutive scores ≥ 0.40 | Internal level |
|---|---|---:|---:|---:|---|
| 2:00 | A (seventh slice) | 0.10 | 0.092 | 0 | Low |
| 2:05 | B | 0.85 | 0.319 | 1 | Low |
| 2:10 | B | 0.85 | 0.478 | 2 | Medium |
| 2:15 | B | 0.85 | 0.590 | 3 | Medium |
| 2:20 | B | 0.85 | 0.668 | 4 | High |
| 2:25 | B | 0.85 | 0.723 | 5 | High |

Only the final checkpoint result is returned. In this example the transfer receives **High**. A transfer at 2:10 could still receive Low or Medium. There is no guaranteed 20-second detection time.

### What the payment or transfer screen does

| Situation | Returned signal | Step-up decision |
|---|---|---|
| Fresh High, current shadow mode | High | No prompt. The mock transaction can proceed. |
| Fresh High, shadow mode disabled | High | The host receives `shouldStepUp = true` and decides how to verify the user. |
| Fresh Low or Medium | Low or Medium | No step-up recommendation. |
| Too few samples, disabled monitoring, overheating or inference error | Last available scheduled signal or `nil` | No step-up recommendation, even if the fallback signal says High. |

Use `shouldStepUp` to decide whether to challenge. A checkpoint returns advice to its caller. A scheduled transition into High can separately request verification when a host installs a responder and disables shadow mode. The demo uses shadow mode.

[BehavioralAnomalyEngine.swift, lines 177–187](../LocalPackages/WFBehaviouralAnomaly/Sources/WFBehaviouralAnomaly/services/BehavioralAnomalyEngine.swift#L177)

```swift
let id = generation
func finish(_ fresh: AnomalyRiskSignal? = nil) -> AnomalyCheckpointResult {
  let valid =
    id == generation && !Task.isCancelled && flags.isEnabled && !background
    && !context.deviceConditions.current.thermal
  let measured = valid ? fresh : nil
  let challenge = measured?.level == .high && !flags.shadowMode
  let fallback = id == generation ? currentSignal() : nil
  events.report(
    .checkpointAssessed(checkpoint, measured: measured != nil, shouldStepUp: challenge))
  return .init(signal: measured ?? fallback, shouldStepUp: challenge)
```

A reported successful step-up resets scores, clears the session anchor, clears buffered samples and enrollment candidates, and starts a five-minute cooldown within the current session. Enrollment must qualify again. A failed step-up does not clear risk and disqualifies the session for enrollment.

### What is saved at the end of session 4?

If a scheduled window becomes Medium or High, the program marks the session as `tainted`. The earlier twelve clean windows do not override that decision. Without a successful verification reset, the next save retains **[A1, A2]**. The independent baseline can retain earlier Low window scores.

## 5. Important edge cases in the current implementation

### A checkpoint alone does not prevent enrollment

This is the most important distinction between the scheduled and transaction paths. The checkpoint returns before the code that updates calibration, enrollment eligibility or the session anchor.

[AnomalyPipeline.swift, lines 294–310](../LocalPackages/WFBehaviouralAnomaly/Sources/WFBehaviouralAnomaly/common/AnomalyPipeline.swift#L294)

```swift
guard let risk = fusion.add(scores, at: now) else { return nil }
if checkpoint {
  return AnomalyAssessment(
    risk: risk, channelScores: scores, isCalibrating: calibrator.isCalibrating)
}
calibrator.record(windowScore: risk.windowScore, level: risk.level)
if risk.level != .low { tainted = true } else { clean += 1 }
for w in batch where w.reference == .recent && recent[w.input.channel] != nil {
  let ch = w.input.channel
  if touches[ch] == nil
    && (anchors[ch] == nil
      || (risk.level == .low && (anchor[ch]?.score ?? 1) < c.anchorRefreshScore))
  {
    anchors[ch] = w.raw
  }
  if profile != nil && risk.level == .low { candidates[ch] = w.raw }
}
```

Consider B confirming a transfer at 2:25, receiving High in shadow mode and signing out at 2:26. The next scheduled check at 2:30 never runs. The session can still save the latest eligible candidate from A’s earlier Low windows. The checkpoint itself does not add B’s readings to the profile. If previous scheduled windows had already accepted some of B’s readings as Low, those could also influence the saved candidate.

**Suggested hardening.** Consider disqualifying a session on a fresh Medium or High checkpoint without incrementing the clean-window count or training the baseline twice. This is a recommendation, not current behavior.

### Other limitations

- **Immediate login.** A saved profile still needs current observations. A delayed follow-up after warm-up could provide earlier evidence than the first periodic batch.
- **Similar handling.** B can resemble A, and A can change posture, grip or hands. Risk is evidence of change, not proof of fraud. A first-time impostor whose entire session stays Low could contribute a sample.
- **Shadow mode.** The default records the risk without challenging the customer. The demo’s verification flow is simulated.
- **Sparse or excluded channels.** Motion scoring can be skipped during recognized movement when activity access is available. Assistive input can suppress touch scoring. Six channels are supported, but any individual result can use fewer.
- **Backgrounding and sign-out.** Backgrounding stops sensors and clears rolling buffers while retaining the session anchor. Sign-out releases the active pipeline. Saved profile samples and calibration history remain in the device-only Keychain.
- **Privacy.** Cross-login comparison is enabled by default. The Keychain profile contains selected Float32 behavioral sequences, not just derived thresholds. Do not describe all raw measurements as RAM-only.

## 6. Configuration and code reference

| Setting | Default | Effect |
|---|---:|---|
| `isCrossSessionProfileEnabled` | `true` | Load and save per-account handling samples. |
| `shadowMode` | `true` | Suppress step-up requests. |
| `motionSampleRate` | 25 Hz | Target rate for motion readings. |
| `minimumMotionPoints` / `minimumTouchPoints` | 128 / 24 | Minimum usable observations before a channel can contribute. |
| `backgroundInferenceInterval` / `backgroundSliceSpacing` | 30 s / 10 s | Scheduled checks while the app is active. |
| `checkpointLookback` / `checkpointSliceSpacing` | 60 s / 5 s | On-demand history and spacing. |
| `minimumProfileSessionWindows` | 6 | Low scheduled windows needed for enrollment eligibility. |
| `minimumProfileSamples` | 2 | Prior enrolled samples needed for a channel to participate. |
| `maxProfileSamplesPerChannel` | 3 | Keep the newest three enrolled sequences per channel. |
| `minimumBaselineSessions` / `minimumBaselineWindows` | 5 / 60 | Both requirements must be met before personal thresholds apply. |
| `baselineMediumPercentile` / `baselineHighPercentile` | 95th / 99th | Personal thresholds use these percentiles with minimum values of 0.30 and 0.45. |
| `ewmaAlpha` | 0.30 | Weight assigned to the newest window during smoothing. |
| `consecutiveWindowsForHigh` | 3 | Consecutive scores at or above Medium required to enter High. |
| `hysteresisMargin` | 0.15 | Helps prevent rapid switching near a threshold. |
| `cooldownDuration` | 300 s | Suppress repeated prompts after successful verification. |

### How the model produces a channel score

The bundled model accepts 512 context points and produces 103 quantiles over 16 forecast steps. The pipeline holds out up to 16 motion readings, about 0.64 seconds at 25 Hz, or eight touch observations. This forecast horizon differs from the 30-second scheduling interval and the 60-second checkpoint lookback.

The scorer compares observed values with the forecast’s 10th–90th percentile band. It adjusts for the expected 20% miss rate and combines the excess miss fraction with normalized quantile loss. The default weights are 70% and 30%. These per-channel errors feed the comparison table in session 3.

### Where to inspect the implementation

| Question | Source |
|---|---|
| Which settings and feature flags apply? | [Configuration](../LocalPackages/WFBehaviouralAnomaly/Sources/WFBehaviouralAnomaly/models/AnomalyConfiguration.swift) and [feature flags](../LocalPackages/WFBehaviouralAnomaly/Sources/WFBehaviouralAnomaly/services/AnomalyFeatureFlags.swift) |
| How are historical samples packed and stored? | [Handling profile](../LocalPackages/WFBehaviouralAnomaly/Sources/WFBehaviouralAnomaly/models/HandlingProfile.swift) and [Keychain storage](../LocalPackages/WFBehaviouralAnomaly/Sources/WFBehaviouralAnomaly/services/BaselineStore.swift) |
| How are prediction errors scored? | [Anomaly scorer](../LocalPackages/WFBehaviouralAnomaly/Sources/WFBehaviouralAnomaly/common/AnomalyScorer.swift) |
| How are personalized limits calculated? | [Baseline calibrator](../LocalPackages/WFBehaviouralAnomaly/Sources/WFBehaviouralAnomaly/common/BaselineCalibrator.swift) |
| When does the banking app call the detector? | [Demo session and submission](../BankingProject/DemoBank.swift) and [transaction review](../BankingProject/MoneyScreen.swift) |
| Which tests cover these behaviors? | [Enrollment and isolation](../LocalPackages/WFBehaviouralAnomaly/Tests/WFBehaviouralAnomalyTests/EngineTests.swift), [handover replay](../LocalPackages/WFBehaviouralAnomaly/Tests/WFBehaviouralAnomalyTests/PipelineReplayTests.swift) and [hybrid checkpoints](../LocalPackages/WFBehaviouralAnomaly/Tests/WFBehaviouralAnomalyTests/HybridInferenceTests.swift) |

## 7. How to observe the four sessions in the demo

1. Use the same physical iPhone and the same demo profile. Start with no previously enrolled samples if you want to reproduce the first-login case.
2. Have A sign in, interact naturally for five minutes and sign off. Repeat once. Use a mixture of taps and swipes. Inspect **Menu → Behavioral Anomaly** during each session.
3. Have B use the same demo profile. Check the login result, then observe scheduled risk after approximately 30 and 60 seconds. Record whether a scheduled window reaches Medium or High before sign-out.
4. Have A sign in again and use the phone for two minutes. Hand the unlocked phone to B without backgrounding the app. Have B confirm a mock transfer at about 2:25. Compare that receipt with the next scheduled result.
5. Inspect recent checkpoints before signing out. Sign-out clears the demo’s checkpoint list. For debugging, place a breakpoint in `case .enrolled` inside `AnomalyPipeline.consume` to inspect the closest historical score for each channel.

**Interpretation.** Session 3 relies mainly on the saved profile because the session anchor belongs to B. Session 4 also has A’s earlier motion as a reference. That gives the detector an additional comparison, but only real-device trials can establish how reliably either scenario is detected.
