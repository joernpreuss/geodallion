# ADR-0009: In-AWS fetch via Glue Python Shell — streaming multipart, no local disk

- **Status:** Accepted
- **Date:** 2026-05-19
- **Last updated:** 2026-05-20 (editorial)
- **Relates to:** [ADR-0003: AWS as the cloud platform](0003-aws-as-cloud-platform.md)
- **Relates to:** [ADR-0005: S3 raw bucket hardening](0005-s3-raw-bucket-hardening.md)
- **Relates to:** [ADR-0008: Sedona on Glue for the Bronze spatial transform](0008-glue-sedona-for-bronze-spatial-transforms.md)

## Context

The pipeline opens with a fetch stage: pull external sources (Geofabrik OSM PBF snapshots up to multi-GB, regional shapefile bundles, smaller JSON extracts) into the raw S3 bucket so the downstream Sedona-on-Glue transform (see [ADR-0008](0008-glue-sedona-for-bronze-spatial-transforms.md)) has a stable input. The fetch is conceptually a single step — HTTP read → S3 write — but the size range spans four orders of magnitude (kilobytes to gigabytes), which constrains compute choice.

Compute candidates:

- **AWS Lambda (streaming `urllib.request` → `boto3` multipart).** Pure HTTP-and-S3 workload, 15-min timeout, configurable `/tmp` up to 10 GB. Streaming pattern avoids the `/tmp` size coupling — `urllib.request.urlopen(...)` chunked-read straight into `boto3` `MultipartUpload`.
- **AWS Glue Python Shell job.** Same kind of workload but on Glue's runtime. Smallest DPU shape is 0.0625 (1/16 DPU), billed per second. No local disk constraint to plan around. Callable from Step Functions via `glue:startJobRun` with arguments.
- **AWS Fargate / ECS task.** Flexible runtime, but task-launch latency and the IAM/networking surface are overkill for one HTTP→S3 step.
- **Upstream Sedona Spark job reads the URL directly.** Conflates fetch with transform; a transform-job retry re-downloads the source. Loses the "raw bytes captured" milestone as a separate, independently-retryable state.

The fetch surface spans Germany-scale Geofabrik PBFs (~4.5 GiB) down to small JSON extracts (kilobytes) and the LANUV Wasserschutzgebiete shapefile bundle in between. Two factors push toward a shape without local-disk reasoning:

- Lambda's `/tmp` ceiling and the operational reasoning around "do we need to bump ephemeral storage on this function" is a recurring tax, even though the streaming pattern in principle decouples from local storage.
- The same fetch pattern needs to run for sources of very different sizes (kilobytes to gigabytes). A single shape that scales across both ends, without per-function tuning, is preferable to a Lambda that gets re-sized per source.

The streaming-multipart approach itself — chunked `urllib.request.urlopen` → `boto3.MultipartUpload`, atomic `CompleteMultipartUpload`, no `/tmp` use — is the right pattern. The question is only where it runs.

## Decision

In-AWS fetch runs as a **Glue Python Shell job** at the smallest DPU shape (0.0625), invoked from Step Functions via `glue:startJobRun`. The fetcher reads `urllib.request.urlopen(...)` in chunks straight into `boto3` `MultipartUpload`; nothing touches `/tmp`. Stdlib `urllib.request` — Glue Python Shell preinstalls `boto3`, so keeping the rest stdlib avoids the `--additional-python-modules` configuration. `CompleteMultipartUpload` is the atomic write boundary, so partial downloads never leave a half-written object at the final key.

Each external source has its own Python Shell job (Geofabrik PBF, LANUV shapefile bundle, future sources). Step Functions can fan them out under a `Parallel` state when scheduled together; each branch retries independently.

Lambda remains the correct shape for low-latency request-path code (the FastAPI handlers); it is not the right shape for variable-size batch downloads, which is why fetch lives on Glue Python Shell.

## Consequences

### Positive

- **No local-disk reasoning.** Glue Python Shell has no `/tmp` size ceiling the operator needs to plan around; the streaming pattern simply works regardless of source size. One shape for kilobytes through gigabytes.
- **Cost-efficient at this scale.** 0.0625 DPU billed per second, ~$0.44/DPU-hour. A 7.5-minute multi-GiB transfer runs in single-digit cents. Below Lambda's per-invocation pricing once the work is non-trivial.
- **Step-Functions-native invocation.** `glue:startJobRun` is a first-class Step Functions integration with built-in `.sync` semantics — the state machine waits on the job's terminal state without custom polling. Same integration as the Glue Spark job in [ADR-0008](0008-glue-sedona-for-bronze-spatial-transforms.md), which keeps the orchestration vocabulary uniform.
- **Atomic write boundary on `CompleteMultipartUpload`.** A killed fetcher mid-stream leaves staged parts that `AbortMultipartUpload` (or an S3 lifecycle rule on incomplete multipart uploads) cleans up; the final key never appears with partial content. No `.partial`-rename trick needed.
- **One fetcher script per source, independently scheduled.** Geofabrik on a monthly cron, LANUV shapefile on a less-frequent refresh, on-demand sources triggered via Step Functions execution — all visible as separate jobs in CloudWatch, separate retries, separate IAM if needed.

### Negative / Trade-offs

- **Spin-up latency is ~30 s** for a Glue Python Shell job, versus Lambda's ~200 ms cold start. Irrelevant for monthly batch jobs, would matter if this code ever moved into a request path (which it does not).
- **DPU-second minimum** still applies — sub-second fetches bill the minimum. Acceptable because the actual sources are tens of seconds to minutes; not the right shape for true streaming or per-request invocation.
- **No `/tmp` access at all** in Glue Python Shell. The streaming pattern fits the constraint, but any future fetcher logic that wants to materialise a file to disk would need a different host.
- **No resume across job invocations.** A killed Python Shell job mid-stream restarts the multipart at part 1. Acceptable at the current size class (minutes of wasted work on retry); would force a different design (checkpointed parts + S3 list-parts on resume) at planet-scale.

### Follow-ups / Out of scope

- **MD5 verify against the upstream sidecar** for sources that publish one (Geofabrik ships `<file>.osm.pbf.md5`). Compute MD5 in stream during the fetch, compare on completion; reject the final `CompleteMultipartUpload` on mismatch. Planned as a near-term hardening, not a blocker.
- **Snowpipe Auto-Ingest** would replace the fetch stage entirely for sources that arrive via S3 event rather than HTTP pull. Not in scope while the fetch surface is HTTP-based.
- **DataSync from an upstream S3 mirror** would replace the Python Shell job with a managed S3-to-S3 transfer if a mirrored copy of the upstream source ever exists. Today's upstreams publish only HTTP endpoints.
- **S3 lifecycle rule for incomplete multipart uploads** (auto-abort after N days) — defensive cleanup for the small fraction of failed fetches that don't abort cleanly. Cheap to add, listed for completeness.
