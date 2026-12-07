#!/usr/bin/env python3
# Managed by ansible/pbs-ceph-backup.yml. Ensures one read-only statement (Sid) for an RGW user in a bucket's policy,
# keeping every other statement. Runs with the bucket OWNER's keys (only the owner may set a policy).
# env: ENDPOINT BUCKET OWNER_ACCESS_KEY OWNER_SECRET_KEY READER_UID SID
# Prints "changed" or "unchanged"; exits non-zero on error.
import json
import os

import boto3
from botocore.exceptions import ClientError

e = os.environ
bucket, sid = e["BUCKET"], e["SID"]
s3 = boto3.client(
    "s3",
    endpoint_url=e["ENDPOINT"],
    aws_access_key_id=e["OWNER_ACCESS_KEY"],
    aws_secret_access_key=e["OWNER_SECRET_KEY"],
    region_name="default",
)
want = {
    "Sid": sid,
    "Effect": "Allow",
    "Principal": {"AWS": [f"arn:aws:iam:::user/{e['READER_UID']}"]},
    "Action": ["s3:GetObject", "s3:ListBucket", "s3:GetBucketLocation"],
    "Resource": [f"arn:aws:s3:::{bucket}", f"arn:aws:s3:::{bucket}/*"],
}
try:
    policy = json.loads(s3.get_bucket_policy(Bucket=bucket)["Policy"])
except ClientError as err:
    if err.response["Error"]["Code"] != "NoSuchBucketPolicy":
        raise
    policy = {"Version": "2012-10-17", "Statement": []}

stmts = policy.get("Statement", [])
if isinstance(stmts, dict):
    stmts = [stmts]
if [s for s in stmts if s.get("Sid") == sid] == [want]:
    print("unchanged")
else:
    policy["Statement"] = [s for s in stmts if s.get("Sid") != sid] + [want]
    s3.put_bucket_policy(Bucket=bucket, Policy=json.dumps(policy))
    print("changed")
