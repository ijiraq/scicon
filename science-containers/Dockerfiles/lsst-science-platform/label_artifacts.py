"""Apply existing global CANFAR labels to the two published LSST digests."""

import base64
import http.client
import json
import os
import re
from urllib.parse import quote

ARTIFACTS = "projects/lsst/repositories/sciplat-lab/artifacts/"


def harbor(path, label_id=None):
    # Public reads also work when the publisher cannot authenticate to the API.
    headers = {"Accept": "application/json"}
    body = None
    method = "GET"
    if label_id is not None:
        method = "POST"
        user = os.environ["ROBOT"].strip()
        secret = os.environ["PASSWORD"].strip()
        if not user or not secret:
            raise RuntimeError("Publisher credentials missing")
        auth = base64.b64encode(f"{user}:{secret}".encode()).decode()
        headers.update({"Authorization": f"Basic {auth}", "Content-Type": "application/json"})
        body = json.dumps({"id": label_id})

    conn = http.client.HTTPSConnection("images.canfar.net", timeout=30)
    try:
        conn.request(method, "/api/v2.0/" + path, body, headers)
        response = conn.getresponse()
        data = response.read()
        print(f"{method} {path} HTTP {response.status}")
        # A concurrent label assignment can cause a conflict. Verify it below.
        if label_id is not None and response.status == 409:
            return
        if not 200 <= response.status < 300:
            raise RuntimeError(f"{method} {path} returned HTTP {response.status}")
        if method == "GET":
            return json.loads(data)
    finally:
        conn.close()


def labels_on(digest):
    artifact = harbor(ARTIFACTS + quote(digest, safe="") + "?with_label=true")
    if artifact["digest"] != digest:
        raise RuntimeError("Unexpected Harbor artifact digest")
    return {label["id"] for label in artifact.get("labels") or []}


def main():
    all_labels = ("notebook", "headless", "contributed")
    targets = [
        ("WebTerm", os.environ["WEBTERM_DIGEST"], all_labels),
        ("T3 Code", os.environ["T3_DIGEST"], ["contributed"]),
    ]
    ids = {}
    for name in all_labels:
        matches = harbor(f"labels?scope=g&name={name}")
        matches = [item["id"] for item in matches
                       if item["scope"] == "g" and item["name"] == name]
        if len(matches) != 1:
            raise RuntimeError(f"Expected one global Harbor label named {name}")
        ids[name] = matches[0]

    for service, digest, names in targets:
        if not re.fullmatch(r"sha256:[0-9a-f]{64}", digest):
            raise RuntimeError(f"Invalid {service} digest")
        existing = labels_on(digest)
        for name in names:
            if ids[name] not in existing:
                print(f"Applying {name} to {service} {digest}")
                harbor(ARTIFACTS + quote(digest, safe="") + "/labels", ids[name])
        verified = labels_on(digest)
        missing = [name for name in names if ids[name] not in verified]
        if missing:
            raise RuntimeError(f"{service} {digest} missing {missing}")
        print(f"Verified {service} {digest}: {', '.join(names)}")


if __name__ == "__main__":
    main()
