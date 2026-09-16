# -*- coding: utf-8 -*-
"""GitHub Actions -> 腾讯云 COS 同步脚本

用法（workflow sync_to_cos.yml 调用）:
    python deploy/cos_sync.py \\
        --bucket styleme-data-1250000000 \\
        --region ap-guangzhou \\
        --secret-id $COS_SECRET_ID \\
        --secret-key $COS_SECRET_KEY \\
        --dirs trends products models \\
        --cache-control 'public,max-age=600'

说明:
- 递归上传指定目录，设置 Cache-Control（数据带短缓存，模型可设更长）。
- 可选 --purge-cdn 配合 CDN 域名刷新（需腾讯云 cdn sdk）。
"""
import argparse
import os
import sys

from qcloud_cos import CosConfig, CosS3Client  # pip install cos-python-sdk-v5


def upload_dir(client, bucket: str, local_dir: str, prefix: str,
               cache_control: str, content_type_map: dict) -> int:
    count = 0
    for root, _dirs, files in os.walk(local_dir):
        for name in files:
            local_path = os.path.join(root, name)
            rel = os.path.relpath(local_path, local_dir)
            key = (prefix + "/" + rel) if prefix else rel
            key = key.replace("\\", "/")

            ext = os.path.splitext(name)[1].lower()
            content_type = content_type_map.get(ext, "application/octet-stream")

            with open(local_path, "rb") as fp:
                client.put_object(
                    Bucket=bucket,
                    Body=fp,
                    Key=key,
                    ContentType=content_type,
                    CacheControl=cache_control,
                    StorageClass="STANDARD",
                )
            count += 1
            print("uploaded:", key)
    return count


def main() -> int:
    parser = argparse.ArgumentParser(description="sync local dirs to Tencent COS")
    parser.add_argument("--bucket", required=True)
    parser.add_argument("--region", default="ap-guangzhou")
    parser.add_argument("--secret-id", required=True)
    parser.add_argument("--secret-key", required=True)
    parser.add_argument("--dirs", nargs="+", required=True, help="dirs to upload")
    parser.add_argument("--prefix", default="", help="COS key prefix")
    parser.add_argument("--cache-control", default="public,max-age=600")
    args = parser.parse_args()

    config = CosConfig(
        Region=args.region,
        SecretId=args.secret_id,
        SecretKey=args.secret_key,
        Scheme="https",
    )
    client = CosS3Client(config)

    content_types = {
        ".json": "application/json; charset=utf-8",
        ".jpg": "image/jpeg",
        ".jpeg": "image/jpeg",
        ".png": "image/png",
        ".webp": "image/webp",
        ".gguf": "application/octet-stream",
        ".tflite": "application/octet-stream",
        ".txt": "text/plain; charset=utf-8",
    }

    total = 0
    for d in args.dirs:
        if not os.path.isdir(d):
            print("[warn] dir not found, skip:", d)
            continue
        total += upload_dir(client, args.bucket, d, args.prefix,
                            args.cache_control, content_types)
    print("DONE, uploaded %d files" % total)
    return 0


if __name__ == "__main__":
    sys.exit(main())
