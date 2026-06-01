"""Glue Python Shell job — stream Geofabrik PBF → S3 multipart (no local disk).

Replaces the local-disk path of ``fetch-geofabrik-pbf.py`` for in-AWS runs:
streams from a Geofabrik HTTP URL directly into an S3 multipart upload from a
Glue Python Shell job (0.0625 DPU), so neither the file nor the bandwidth
ever touches the user's machine. Geofabrik ↔ AWS eu-central-1 is
Frankfurt ↔ Frankfurt, so download is bounded by Geofabrik's egress rate.

Intended Terraform target::

    resource "aws_glue_job" "fetch_geofabrik" {
      name         = "geodallion-dev-fetch-geofabrik"
      role_arn     = aws_iam_role.glue_service.arn
      glue_version = "3.0"
      max_capacity = 0.0625
      timeout      = 120  # minutes

      command {
        name            = "pythonshell"
        script_location = "s3://geodallion-dev-raw-<ACCOUNT_ID>/scripts/glue_pythonshell_fetch_geofabrik.py"
        python_version  = "3.9"
      }
    }

Triggered ad-hoc via::

    aws glue start-job-run \\
      --job-name geodallion-dev-fetch-geofabrik \\
      --arguments '{"--SOURCE_URL":"https://download.geofabrik.de/europe/germany-latest.osm.pbf","--S3_KEY":"raw/geofabrik/germany-260511.osm.pbf"}'

Account ID is resolved at runtime via STS — no templating into the script.
boto3 is preinstalled on Glue Python Shell; everything else is stdlib.
"""

# boto3/botocore are provided by the Glue Python Shell runtime, not installed
# locally, so pyright cannot resolve them in the dev venv.
# pyright: reportMissingImports=false

import argparse
import sys
import time
import urllib.request
from typing import TypedDict

import boto3
from botocore.config import Config

PART_SIZE = 64 * 1024 * 1024  # 64 MiB → ~64 parts for 4 GiB, well under 10k limit
READ_CHUNK = 1024 * 1024  # 1 MiB read buffer
HTTP_TIMEOUT = 300  # seconds; Geofabrik can take a while to start streaming

S3_CLIENT_CONFIG = Config(retries={"max_attempts": 10, "mode": "adaptive"})


class CompletedPart(TypedDict):
    ETag: str
    PartNumber: int


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--SOURCE_URL", required=True)
    parser.add_argument("--S3_KEY", required=True)
    args, _ = parser.parse_known_args()

    account_id = boto3.client("sts").get_caller_identity()["Account"]
    bucket = f"geodallion-dev-raw-{account_id}"
    print(f"Source : {args.SOURCE_URL}")
    print(f"Target : s3://{bucket}/{args.S3_KEY}")
    sys.stdout.flush()

    s3 = boto3.client("s3", config=S3_CLIENT_CONFIG)
    t0 = time.perf_counter()
    mpu = s3.create_multipart_upload(Bucket=bucket, Key=args.S3_KEY)
    upload_id = mpu["UploadId"]
    parts: list[CompletedPart] = []
    part_number = 0  # tracked for error context if failure occurs before first part
    bytes_in = 0
    # Content-Length from response header; stays 0 if HTTP fails before headers
    total = 0

    try:
        req = urllib.request.Request(
            args.SOURCE_URL,
            headers={"User-Agent": "geodallion/0.1-glueshell"},
        )
        with urllib.request.urlopen(req, timeout=HTTP_TIMEOUT) as resp:
            if resp.status != 200:
                raise RuntimeError(f"HTTP {resp.status} from {args.SOURCE_URL}")

            total = int(resp.headers.get("Content-Length", "0"))
            print(f"Size   : {total / (1024**2):,.1f} MiB")
            sys.stdout.flush()

            buf = bytearray()
            part_number = 1

            while True:
                chunk = resp.read(READ_CHUNK)
                if not chunk:
                    break
                buf.extend(chunk)
                bytes_in += len(chunk)

                while len(buf) >= PART_SIZE:
                    body = bytes(buf[:PART_SIZE])
                    buf = buf[PART_SIZE:]
                    pt = s3.upload_part(
                        Bucket=bucket,
                        Key=args.S3_KEY,
                        PartNumber=part_number,
                        UploadId=upload_id,
                        Body=body,
                    )
                    parts.append({"ETag": pt["ETag"], "PartNumber": part_number})
                    pct = (bytes_in / total) if total else 0.0
                    print(
                        f"  part {part_number:3d}: "
                        f"{bytes_in / (1024**2):>7,.0f} / "
                        f"{total / (1024**2):>7,.0f} MiB ({pct:.1%})"
                    )
                    sys.stdout.flush()
                    part_number += 1

            if buf:
                pt = s3.upload_part(
                    Bucket=bucket,
                    Key=args.S3_KEY,
                    PartNumber=part_number,
                    UploadId=upload_id,
                    Body=bytes(buf),
                )
                parts.append({"ETag": pt["ETag"], "PartNumber": part_number})
                print(f"  part {part_number:3d}: final {len(buf) / (1024**2):,.1f} MiB")
                sys.stdout.flush()

        if total > 0 and bytes_in != total:
            raise RuntimeError(
                f"Size mismatch before complete: streamed {bytes_in} bytes, "
                f"Content-Length advertised {total}"
            )

        complete_resp = s3.complete_multipart_upload(
            Bucket=bucket,
            Key=args.S3_KEY,
            UploadId=upload_id,
            MultipartUpload={"Parts": parts},
        )
        elapsed = time.perf_counter() - t0
        throughput = (bytes_in / (1024**2)) / elapsed if elapsed > 0 else 0
        print(
            f"Done   : {bytes_in / (1024**2):,.1f} MiB in {elapsed:.1f}s "
            f"({throughput:.1f} MiB/s)"
        )
        print(f"S3 ETag     : {complete_resp.get('ETag', '(missing)')}")
        print(f"S3 VersionId: {complete_resp.get('VersionId', '(unversioned)')}")
    except Exception as e:
        print(
            f"ERROR  : {type(e).__name__}: {e}\n"
            f"  upload_id      = {upload_id}\n"
            f"  bucket         = {bucket}\n"
            f"  key            = {args.S3_KEY}\n"
            f"  parts_uploaded = {len(parts)}\n"
            f"  last_part_num  = {part_number}\n"
            f"  bytes_streamed = {bytes_in}\n"
            f"  content_length = {total}",
            file=sys.stderr,
        )
        sys.stderr.flush()
        s3.abort_multipart_upload(Bucket=bucket, Key=args.S3_KEY, UploadId=upload_id)
        raise


if __name__ == "__main__":
    main()
