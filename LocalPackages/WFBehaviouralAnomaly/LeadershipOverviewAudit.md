# Behavioral anomaly detection — leadership overview audit

Reviewed December 23, 2026 against the supplied eight-section overview, the local Swift package and the Canyon Bank demo. The implementation supports a **shadow-mode prototype**. Production authentication, risk delivery and pilot results remain outstanding.

## Evidence and scope

I ran `swift test --package-path LocalPackages/WFBehaviouralAnomaly` from the app root. All 34 package tests passed on macOS. The [hybrid tests](Tests/WFBehaviouralAnomalyTests/HybridInferenceTests.swift) include an actual bundled Core ML prediction on synthetic motion. They verify a Low scheduled result at 30 seconds and a High checkpoint at 60 seconds after a simulated change around 35 seconds. That exercise does not measure detection latency, accuracy or battery impact on real customers. The app integration was inspected in source for this review. No physical device test, network capture, bank environment or vendor configuration was part of this audit.

## 1–2. Customer problem and detection flow

| Overview claim | Finding | Implementation evidence |
|---|---|---|
| Sign-in establishes identity | Demo only. One fixed demo profile signs in without password, MFA or biometrics. Production needs an authenticated user key. | [DemoBank](../../BankingProject/DemoBank.swift#L124) |
| Detect a different holder mid-session | Implemented as a change in handling risk. A session reference can expose a sustained change after recent behavior has adapted. It cannot establish the person's identity or prove takeover. | [Pipeline](Sources/WFBehaviouralAnomaly/common/AnomalyPipeline.swift#L137), [replay tests](Tests/WFBehaviouralAnomalyTests/PipelineReplayTests.swift) |
| Sense six signals | Implemented. Acceleration and rotation magnitudes, pitch, roll, swipe velocity and inter-tap interval. Motion targets 25 Hz. Touch events arrive when the user interacts. Channels can be missing. | [Motion source](Sources/WFBehaviouralAnomaly/services/MotionSensorSource.swift#L22), [touch source](Sources/WFBehaviouralAnomaly/services/TouchDynamicsObserver.swift#L57) |
| Learn normal behavior | Personal thresholds come from low-risk scheduled scores after at least five sessions and 60 windows. Chronos weights stay fixed. Model-version changes reset calibration. | [Calibration](Sources/WFBehaviouralAnomaly/common/BaselineCalibrator.swift), [defaults](Sources/WFBehaviouralAnomaly/models/AnomalyConfiguration.swift#L73) |
| Compare handling across logins | Enabled by default. At least two enrolled samples per channel are required. Defaults keep up to three and require six clean windows per qualifying session. Even with a profile, fresh measurements are needed. | [Flags](Sources/WFBehaviouralAnomaly/services/AnomalyFeatureFlags.swift), [profile](Sources/WFBehaviouralAnomaly/models/HandlingProfile.swift) |
| Predict the next few seconds | Revise wording. The model predicts a held-out part of recorded behavior from preceding samples. Motion uses 16 steps at 25 Hz, about 0.64 seconds. Touch uses eight events, with variable elapsed time. Forecast duration differs from the history reviewed. | [Model descriptor](Sources/WFBehaviouralAnomaly/services/TimeSeriesForecasting.swift#L30), [window construction](Sources/WFBehaviouralAnomaly/common/AnomalyPipeline.swift#L137) |
| Score differences and decide Low, Medium or High | Implemented. Quantile-band misses and pinball loss feed weighted channel fusion, exponential smoothing, consecutive-window checks and hysteresis. Unavailable is distinct from Low. | [Scorer](Sources/WFBehaviouralAnomaly/common/AnomalyScorer.swift), [fusion](Sources/WFBehaviouralAnomaly/common/AnomalyScoreAggregator.swift#L40) |
| Ask for verification at payment or transfer | Both confirmation paths await an assessment. A fresh High can recommend verification outside shadow mode. Demo verification is simulated. A separately configured responder can also receive scheduled High transitions, so leave it unwired for transaction-only enforcement. | [Submission](../../BankingProject/DemoBank.swift#L175), [mock verification](../../BankingProject/MoneyScreen.swift#L183), [engine](Sources/WFBehaviouralAnomaly/services/BehavioralAnomalyEngine.swift#L176) |

## 3–4. Scheduling, architecture and retention

| Overview claim | Finding | Implementation evidence |
|---|---|---|
| Sign-in starts monitoring | Yes, after model loading and when enabled. The login check can return no signal during warm-up. The demo also lets users stop monitoring manually. | [Session](../../BankingProject/DemoBank.swift#L124), [startup](Sources/WFBehaviouralAnomaly/services/BehavioralAnomalyEngine.swift#L96) |
| Every 30 seconds in the background | Hybrid mode schedules approximately every 30 seconds **while the app is active**. Normally three slices at ten-second spacing share one batch. The timer waits after the previous run. Timing can drift and brief changes between slices may be missed. | [Timer](Sources/WFBehaviouralAnomaly/services/BehavioralAnomalyEngine.swift#L139), [batch evaluation](Sources/WFBehaviouralAnomaly/common/AnomalyPipeline.swift#L195) |
| Fresh 60-second check | Up to 12 slices at five-second spacing in one batch, using available history. Earlier context can precede the oldest slice. Checkpoints replay independently of scheduled calibration. Missing or stale inputs can yield a previous signal or nil. | [Checkpoint](Sources/WFBehaviouralAnomaly/services/BehavioralAnomalyEngine.swift#L176), [tests](Tests/WFBehaviouralAnomalyTests/HybridInferenceTests.swift#L55) |
| One to two minutes of RAM | Approximate for motion. Default capacity is 3,042 readings, about 122 seconds at 25 Hz. Each touch buffer holds 2,356 events. These limits count samples, so sparse events can remain longer. The session reference can also last longer. | [Buffer sizing](Sources/WFBehaviouralAnomaly/common/AnomalyPipeline.swift#L34) |
| Stop and erase on background or logout | Partial. Both stop sensors and clear rolling buffers. Background retains the session reference and any profile candidates in memory. Sign-out releases the pipeline. Saved baseline and any enabled profile survive sign-out. No guarantee of immediate memory zeroization. | [Clear buffers](Sources/WFBehaviouralAnomaly/common/AnomalyPipeline.swift#L91), [suspension](Sources/WFBehaviouralAnomaly/services/BehavioralAnomalyEngine.swift#L318) |
| On-device, offline AI | Bundled Chronos 3 Mini runs locally without a scoring server. Optional model downloads require a configured source. Model parity with the original PyTorch pipeline remains unverified. | [Core ML](Sources/WFBehaviouralAnomaly/services/ChronosCoreMLForecaster.swift), [model notes](README.md) |
| Keychain storage and reinstall cleanup | Device-only, unlocked, non-synchronizing Keychain entries store up to 500 derived scores and session metadata. Thresholds are computed from scores. The default handling profile stores actual channel contexts as Float32 samples. On the first successful model startup with a missing install marker, the default context attempts to purge both stores. This is not an uninstall-time wipe. | [Storage](Sources/WFBehaviouralAnomaly/services/BaselineStore.swift#L31), [startup purge](Sources/WFBehaviouralAnomaly/services/BehavioralAnomalyEngine.swift#L147) |

## 5. What leaves the phone

- **Available locally.** [AnomalyRiskSignal](Sources/WFBehaviouralAnomaly/models/AnomalyAssessment.swift#L55) includes all five fields. They are level, score rounded to two decimals, model version, calibration flag and channel count. Section 7 of the slide lists only two of them. Agree on one outbound contract.
- **No bank delivery in the demo.** The app keeps the last 20 checkpoint results in memory. There is no transaction API, fraud-engine integration or BioCatch SDK here. The [default context](Sources/WFBehaviouralAnomaly/utilities/AnomalyLaunchOptions.swift) uses a no-op event reporter and no model endpoint. The optional downloader retrieves model assets. No raw sensor upload was found in the reviewed code.
- **Touch privacy.** The recognizer briefly reads start and end coordinates to calculate distance. It emits timing and velocity. No saved coordinates, key values, finger sizes, screen contents or tapped control identifiers were found. Checkpoint events can disclose the action category to a future host analytics reporter. Review any such integration separately.
- **Retention exception.** The default configuration retains selected handling samples across sign-outs in the device Keychain. The demo discloses this at sign-on. A RAM-only policy would require disabling or redesigning the profile.

## 6. Safeguards

| Safeguard | Finding |
|---|---|
| Fail-open | Missing model, disabled monitoring, heat, insufficient input and thrown errors do not request a challenge. A fallback High signal alone must never drive a prompt. The caller must use shouldStepUp. The public result has no freshness indicator. Submission awaits inference without an explicit deadline, so bounded delay is unproven. |
| About 20 seconds and fewer false alarms | A heuristic only. Three consecutive windows at or above Medium plus a smoothed score at or above High are normally needed to enter High. There is no 20-second elapsed-time rule. Spacing, magnitude, prior state and available channels change the time. No population false-positive evidence was found. |
| Walking, driving and accessibility | [Device conditions](Sources/WFBehaviouralAnomaly/services/DeviceConditionsProvider.swift) suppress motion scoring for recognized activity only with existing authorization. VoiceOver, Switch Control and AssistiveTouch suppress touch scoring. Current conditions apply across the entire batch. Historical activity is not tracked per slice. |
| Five-minute cooldown | Implemented after a reported successful step-up in the same engine session, including checkpoint replay. It does not survive a new pipeline. |
| Shadow pilot and immediate rollback | Shadow mode defaults on. Enablement, shadow mode and threshold overrides are injectable. No live remote configuration, cohort targeting or push rollback is connected. The engine polls flags at startup, scheduled checks and checkpoints. |
| Low power, heat and AI chip | Hybrid scheduling reduces timer frequency. Serious or critical heat suppresses inference while sensors may continue buffering. The 15-second Low Power Mode interval applies to continuous mode. Actual Neural Engine execution, energy, peak memory and end-to-end latency require hardware measurements. |

## 7–8. Comparison, rollout and approvals

The package provides single-device analysis. Cross-device fraud rings and a combined bank decision are outside this implementation. [BioCatch's telemetry description](https://www.biocatch.com/biocatch-connect/fraud-telemetry-collection) describes a range of SDK signals. It does not establish this bank's exact collection rate, payload, offline behavior, pricing or configuration. Confirm those claims using the deployed SDK configuration, observed traffic and contract. Local inference removes a scoring-server dependency. Zero operating cost is unverified.

1. **Internal testing.** The demo and automated tests support this phase. Validate on real iPhones with paired owner and handover sessions, quick grabs, ordinary posture changes, movement and accessibility settings. Compare the exported model against reference predictions.
2. **Shadow pilot.** Obtain privacy, legal and mobile-security review. Define approved retention, shipment fields, cohort assignment, remote controls, rollback time and monitoring. Agree on detection rate, false prompts per session, time to detection, unavailable rate, battery and latency targets.
3. **Limited enforcement.** Choose protected actions and real verification methods. Integrate authenticated customer IDs, bank-side risk delivery and combined decisioning. Test a hung model, cooldown, duplicate prompts, cancellations and failure paths before enforcing.
4. **General availability.** Require measured pilot results, documented approvals and a tested rollback. No evidence of deployment or approvals was supplied.

## Suggested leadership wording

The prototype evaluates changes in device handling and touch timing on the phone. It checks periodically during active sessions and again before simulated payments and transfers. It runs in shadow mode by default. A production host can use a fresh High recommendation to request verification. Real-world accuracy, energy use, retention policy and bank integration remain under review.
