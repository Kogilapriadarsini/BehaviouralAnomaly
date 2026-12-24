# WFBehaviouralAnomaly

The local Swift package implements the behavioral anomaly HLD and LLD in the existing BankingProject app. The existing British spelling is retained for the package and import. It targets iOS 16+ with a macOS 13+ test harness.

## Try it

Open BankingProject.xcodeproj, choose BankingProject and run Debug. Canyon Bank is a fictional demo. Tap **Sign on to demo** to use a fixed profile. Signing on starts monitoring and requests a login checkpoint once the engine is running. The first request usually has too few samples to return a signal.

- **Accounts** shows mock balances and activity. Tap a row for the account history. Demo balances stay in memory until the app process exits.
- **Bill Pay** and **Transfer** open a review sheet. Confirming calls assessNow with payment or transfer before updating balances. Canceling review leaves balances unchanged. A receipt shows the returned signal, which may be unavailable or the previous scheduled result. Shadow mode is enabled by default.
- **Deposit** uses simulated front and back check images and credits a sample amount. The app never accesses the camera. A deposit does not request a separate checkpoint.
- Open **Menu → Behavioral Anomaly** or tap the waveform on Accounts. The screen shows the latest scheduled assessment and up to 20 recent checkpoint results. You can stop or restart monitoring. Debug also offers manual assessments and synthetic replays. Stop monitoring to enable the replay buttons. The steady and handover replays use separate in-memory pipeline state.
- **Menu → Sign off** stops collection and clears checkpoint history. The calibration baseline and enrolled handling samples remain in the device Keychain.

On an iPhone, hold and interact with the device for at least ten seconds before confirming a transaction. Motion requires 128 points at 25 Hz. Wait 30 seconds for the first scheduled check or use **Assess now** after gathering samples. Simulator can run touch-only. Try 25 taps with intervals between 30 ms and three seconds, or 24 swipes. A missing signal is not a low-risk result.

Run from the repository root with

```sh
swift test --package-path LocalPackages/WFBehaviouralAnomaly
xcodebuild -project BankingProject.xcodeproj -scheme BankingProject -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

## Hybrid inference

The default mode collects motion continuously at 25 Hz and buffers touch events while the app is active. Each 30-second foreground timer run scores slices spaced 10 seconds apart in one model batch. Historical slices end at the latest sample at or before each cutoff. They do not score every individual sample. The engine stops collection and clears buffers when the app enters the background.

At a critical point, ask the engine for a fresh assessment. The same API accepts \`.login\`, \`.payment\`, \`.transfer\` and \`.other\`. The checkpoint replays up to 60 seconds at five-second spacing in a single batch, with its own smoothing state. This leaves scheduled progress, calibration and enrollment unchanged. Repeated checkpoints do not accumulate risk. A successful step-up clears the buffers and the cooldown applies to both paths.

\`\`\`swift
let result = await engine.assessNow(for: .payment)
// Only attach result.signal when present.
if result.shouldStepUp {
    let passed = await performHostChallenge()
    engine.stepUpCompleted(success: passed)
}
\`\`\`

Only the caller initiates a checkpoint challenge. Shadow mode, missing data, thermal constraints, disabled collection and inference errors always return false for shouldStepUp. The signal may then contain the last scheduled result or be nil. Never infer a challenge from a fallback level. Login can have too few samples, and short handovers may not meet the consecutive-window threshold. The event behavioral_anomaly_checkpoint_assessed reports the checkpoint, whether measurement succeeded and the decision.

Set \`context.configuration.inferenceMode = .continuous\` before creating the engine for the original five-second cadence (15 seconds in Low Power Mode). Hybrid timing is configurable through backgroundInferenceInterval, backgroundSliceSpacing, checkpointLookback and checkpointSliceSpacing. Intervals and history are bounded to 5–120 seconds, with spacing from five seconds to the associated interval. Device energy savings have not been measured.

## Host integration

- Create one main-actor BehavioralAnomalyEngine for an authenticated session. AnomalyLaunchOptions.makeDefaultContext() supplies the live sources and stores. Set featureFlags and eventReporter before constructing the engine. AnomalyEnvironment.push and pop allow test overrides.
- Attach only the host's normal app window with attach(to:). Call start(userKey:) with a stable, non-secret per-user key after sign-in. Stop on logout. Call deleteBaseline(userKey:) on unenrollment. The demo uses local sign-on and transactions without a backend.
- Read currentSignal() for the latest scheduled result. It contains only risk level, rounded score, model version, calibration flag and channel count. A nil signal indicates unavailable or paused measurement. The app makes no transaction requests. Never send the per-channel assessment.
- Shadow mode is on. To act on a high transition, supply an AnomalyRiskResponding instance retained by the host and disable shadow mode after validation. Return stepUpCompleted(success:) after the challenge. A successful challenge clears the reference and starts five minutes of cooldown.
- Engine state and sensor ingestion run on the main actor. Core ML runs on a separate actor. A generation counter and pipeline revision reject stale callbacks and results. Keychain access is synchronous. Measure UI responsiveness on hardware before deployment.
- Debug launch options include `-behavioralAnomalyForceRisk high` and `-behavioralAnomalyReplay name`. Add a synthetic JSON fixture named name.json to the host bundle for the latter. See Tests/WFBehaviouralAnomalyTests/Fixtures. Replay uses in-memory stores. Debug overrides are excluded from Release.

## Model and pipeline

The bundled Chronos 3 Mini Core ML export uses a float32 context of shape [1,512] and float16 quantile_forecasts of shape [1,103,16]. Quantiles are 0.001, 0.005, 0.01 through 0.99, 0.995 and 0.999. This is the existing approximately 57 MB export, not a compressed Bolt model.

The original export produced NaNs on direct Core ML calls. In the bundled model.mlmodel only the FP16 constant op_470_to_fp16 changed from negative infinity to -10000. This avoids multiplying a zero attention mask by infinity. OriginalModel/model.mlmodel.original preserves the original graph outside the target. The weights are unchanged. The bundled fallback version is finite-mask-v1. Validate against the original Python model before relying on numerical parity. The scoring path reads the requested quantile band because unused FP16 tails can overflow. Invalid values in the selected band fail the tick. The full forecast API validates all 103 levels.

Motion is resampled and touch velocity and inter-tap intervals are log-transformed. A single batch contains recent, session-anchor and any enrolled references. Each uses its own context statistics, held-out observations and normalized quantile losses. Fusion takes the closest enrolled match and the strongest reference per channel, then applies weights, EWMA, consecutive windows and hysteresis. The existing standalone ChronosForecastPipeline remains available for symmetric postprocessing outside this batched path.

Raw buffers clear on background. Session anchors survive background until successful step-up or sign-out. Keychain baselines store only schema, model version, session count and up to 500 derived scores under a hashed account. Cross-login comparison is enabled by default, including in shadow mode. A separate device-only Keychain service retains up to three Float32 sample sequences per channel. A qualifying session needs at least six low-risk scheduled windows. Comparison begins once a channel has samples from two qualifying sessions and enough current readings. All demo sign-ins share one fictional user key.

To opt out, set `isCrossSessionProfileEnabled` to `false` on a `StaticAnomalyFeatureFlags` value and assign it to `context.featureFlags` before creating the engine. Starting monitoring with that setting deletes the user's stored handling profile. Use `engine.deleteBaseline(userKey:)` to remove both the baseline and profile. Review this retention policy before production rollout. No analytics sink is installed by default.

## Optional model provisioning

No endpoint or pin is configured. Supply ChronosModelSource with a trusted HTTPS manifest URL, exact allowed hosts, expected model name and SHA-256 of the exact manifest bytes. For proactive installation call `await context.modelProvider?.startDownloadIfNeeded()`. Otherwise the provider tries a verified local install and the bundle before initiating a download. The manifest has schemaVersion 1, modelName, version, format (mlmodel or mlpackage), and files with path, size in bytes and sha256. Paths resolve relative to the manifest directory. Optional io keys are inputName, outputName, maskName, contextLength, predictionLength and quantileLevels. Change version for each release.

The downloader stages under Application Support and atomically moves validated artifacts into a directory named by the manifest hash. It rechecks the source files and recompiles them on cold load. Downloads use an ephemeral session with cellular, expensive and constrained connections disabled. Tests use injected HTTP and compilation. Validate the actual CDN, hardware latency, battery, memory, accessibility and false positives before rollout.
