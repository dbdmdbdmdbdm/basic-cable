#!/usr/bin/env python3
"""Set up the Basic Cable TestFlight public link.

Runs the whole external-testing path against App Store Connect:
beta app localization -> review details -> public beta group ->
attach the newest build -> (optionally) submit for Beta App Review.

Everything is idempotent: re-running updates in place rather than
creating duplicates, so it is safe to run again after a failure or
after uploading a newer build.

Usage:
    python3 docs/appstore/testflight-setup.py            # set up, do not submit
    python3 docs/appstore/testflight-setup.py --submit   # also submit for Beta App Review

Requires: pip3 install pyjwt requests
"""

import argparse
import json
import sys
import time

try:
    import jwt
    import requests
except ImportError:
    sys.exit("missing deps: pip3 install pyjwt requests")

APP_ID = "6789845288"
ISSUER_ID = "deebc4e9-60b8-48ca-b5cb-b55b43df0463"
# Admin key — App Manager can manage TestFlight too, but group creation
# and review details are safer on Admin.
KEY_ID = "4BRYWJBP8Y"
KEY_PATH = f"/Users/dylan/.appstoreconnect/private_keys/AuthKey_{KEY_ID}.p8"

BASE = "https://api.appstoreconnect.apple.com"
GROUP_NAME = "Public Beta"

# --- TestFlight "Test Information" --------------------------------------

BETA_DESCRIPTION = """\
Basic Cable is a retro cable-TV guide for Tunarr, a free self-hosted \
service that builds live TV channels from your own media library.

No Tunarr server? The app works standalone on its built-in channels \
(weather, and optionally Home Assistant dashboards, Immich photos, and \
security cameras), or tap TRY THE DEMO on the first-run screen for a \
sample lineup.

Free and open source (MIT). No accounts, no tracking, no ads.
Source: https://github.com/dbdmdbdmdbdm/basic-cable"""

WHATS_NEW = """\
- Last-channel flip: jump back to the channel you were just watching
- Favorites: star channels; channel up/down surfs favorites only
- Top Shelf on Apple TV: what's ON NOW from the home screen top row
- Server tools in the quick panel via Home Assistant helpers
- Rich now-playing metadata published to the system and HA
- Quieter tvOS focus navigation"""

REVIEW_NOTES = """\
Basic Cable plays live TV from a Tunarr server the user runs on their \
own home network (https://tunarr.com), so there is no public server to \
test against.

To review without a server: on the first-run "CONNECT TO TUNARR" \
screen, select TRY THE DEMO. This loads a clearly-labeled sample \
channel lineup (yellow DEMO badge) with bundled test-pattern video and \
a fully working guide. Channel 999 (Weather) shows live Open-Meteo \
weather data. EXIT DEMO in Settings returns to setup.

No account or sign-in exists anywhere in the app. No data is collected."""

FEEDBACK_EMAIL = "dbdmcdermott@gmail.com"
MARKETING_URL = "https://github.com/dbdmdbdmdbdm/basic-cable"
PRIVACY_URL = "https://github.com/dbdmdbdmdbdm/basic-cable/blob/main/PRIVACY.md"

REVIEW_CONTACT = {
    "contactFirstName": "Dylan",
    "contactLastName": "McDermott",
    "contactPhone": "415-295-6505",
    "contactEmail": "dbdmcdermott@gmail.com",
    "demoAccountRequired": False,
    "notes": REVIEW_NOTES,
}

# --- plumbing -----------------------------------------------------------


def token():
    key = open(KEY_PATH).read()
    return jwt.encode(
        {"iss": ISSUER_ID, "exp": int(time.time()) + 1200, "aud": "appstoreconnect-v1"},
        key,
        algorithm="ES256",
        headers={"kid": KEY_ID, "typ": "JWT"},
    )


TOK = None


def call(method, path, body=None):
    global TOK
    if TOK is None:
        TOK = token()
    r = requests.request(
        method,
        BASE + path,
        headers={"Authorization": "Bearer " + TOK, "Content-Type": "application/json"},
        data=json.dumps(body) if body else None,
        timeout=60,
    )
    if r.status_code == 403 and "REQUIRED_AGREEMENTS" in r.text:
        sys.exit(
            "BLOCKED: App Store Connect reports a missing or expired agreement.\n"
            "  Sign in and accept it, then re-run:\n"
            "    developer.apple.com -> Account -> Agreements\n"
            "    appstoreconnect.com -> Business\n"
        )
    if not r.ok:
        sys.exit(f"{method} {path} -> {r.status_code}\n{r.text[:1500]}")
    return r.json() if r.text else {}


def step(msg):
    print(f"\n==> {msg}")


# --- the flow -----------------------------------------------------------


def ensure_beta_app_localization():
    step("Beta app localization (description, feedback email)")
    existing = call("GET", f"/v1/apps/{APP_ID}/betaAppLocalizations")
    attrs = {
        "description": BETA_DESCRIPTION,
        "feedbackEmail": FEEDBACK_EMAIL,
        "marketingUrl": MARKETING_URL,
        "privacyPolicyUrl": PRIVACY_URL,
    }
    for loc in existing.get("data", []):
        if loc["attributes"]["locale"] == "en-US":
            call(
                "PATCH",
                f"/v1/betaAppLocalizations/{loc['id']}",
                {"data": {"type": "betaAppLocalizations", "id": loc["id"], "attributes": attrs}},
            )
            print("    updated en-US")
            return
    call(
        "POST",
        "/v1/betaAppLocalizations",
        {
            "data": {
                "type": "betaAppLocalizations",
                "attributes": {**attrs, "locale": "en-US"},
                "relationships": {"app": {"data": {"type": "apps", "id": APP_ID}}},
            }
        },
    )
    print("    created en-US")


def ensure_review_details():
    step("Beta App Review details (contact + demo-mode notes)")
    # betaAppReviewDetails is keyed by the app id.
    call(
        "PATCH",
        f"/v1/betaAppReviewDetails/{APP_ID}",
        {
            "data": {
                "type": "betaAppReviewDetails",
                "id": APP_ID,
                "attributes": REVIEW_CONTACT,
            }
        },
    )
    print("    set")


def ensure_public_group():
    step(f"External beta group {GROUP_NAME!r} with public link")
    groups = call("GET", f"/v1/apps/{APP_ID}/betaGroups?limit=50")
    for g in groups.get("data", []):
        if g["attributes"]["name"] == GROUP_NAME:
            gid = g["id"]
            call(
                "PATCH",
                f"/v1/betaGroups/{gid}",
                {
                    "data": {
                        "type": "betaGroups",
                        "id": gid,
                        "attributes": {"publicLinkEnabled": True, "feedbackEnabled": True},
                    }
                },
            )
            print(f"    reused existing group {gid}")
            return gid
    created = call(
        "POST",
        "/v1/betaGroups",
        {
            "data": {
                "type": "betaGroups",
                "attributes": {
                    "name": GROUP_NAME,
                    "publicLinkEnabled": True,
                    "feedbackEnabled": True,
                },
                "relationships": {"app": {"data": {"type": "apps", "id": APP_ID}}},
            }
        },
    )
    gid = created["data"]["id"]
    print(f"    created group {gid}")
    return gid


def newest_builds():
    step("Newest uploaded build per platform")
    r = call(
        "GET",
        f"/v1/builds?filter[app]={APP_ID}&limit=20&sort=-version"
        "&fields[builds]=version,processingState,expired,uploadedDate,preReleaseVersion"
        "&include=preReleaseVersion",
    )
    by_platform = {}
    included = {i["id"]: i for i in r.get("included", [])}
    for b in r.get("data", []):
        pre = b["relationships"]["preReleaseVersion"]["data"]
        platform = included[pre["id"]]["attributes"]["platform"] if pre else "?"
        a = b["attributes"]
        if a.get("expired"):
            continue
        if platform not in by_platform:
            by_platform[platform] = b
            print(
                f"    {platform}: build {a['version']} "
                f"({a['processingState']}, uploaded {a.get('uploadedDate')})"
            )
    if not by_platform:
        sys.exit(
            "    no unexpired builds found — upload one first:\n"
            "      gh workflow run release.yml -f build_number=40 --ref main"
        )
    return by_platform


def attach(group_id, builds):
    step("Attaching builds to the group")
    data = [{"type": "builds", "id": b["id"]} for b in builds.values()]
    call("POST", f"/v1/betaGroups/{group_id}/relationships/builds", {"data": data})
    for platform, b in builds.items():
        print(f"    {platform}: build {b['attributes']['version']} attached")


def set_whats_new(builds):
    step("Per-build 'What to Test' notes")
    for platform, b in builds.items():
        locs = call("GET", f"/v1/builds/{b['id']}/betaBuildLocalizations")
        done = False
        for loc in locs.get("data", []):
            if loc["attributes"]["locale"] == "en-US":
                call(
                    "PATCH",
                    f"/v1/betaBuildLocalizations/{loc['id']}",
                    {
                        "data": {
                            "type": "betaBuildLocalizations",
                            "id": loc["id"],
                            "attributes": {"whatsNew": WHATS_NEW},
                        }
                    },
                )
                done = True
        if not done:
            call(
                "POST",
                "/v1/betaBuildLocalizations",
                {
                    "data": {
                        "type": "betaBuildLocalizations",
                        "attributes": {"whatsNew": WHATS_NEW, "locale": "en-US"},
                        "relationships": {"build": {"data": {"type": "builds", "id": b["id"]}}},
                    }
                },
            )
        print(f"    {platform}: set")


def submit_for_review(builds):
    step("Submitting for Beta App Review")
    for platform, b in builds.items():
        call(
            "POST",
            "/v1/betaAppReviewSubmissions",
            {
                "data": {
                    "type": "betaAppReviewSubmissions",
                    "relationships": {"build": {"data": {"type": "builds", "id": b["id"]}}},
                }
            },
        )
        print(f"    {platform}: build {b['attributes']['version']} submitted")


def show_link(group_id):
    step("Public link")
    g = call("GET", f"/v1/betaGroups/{group_id}")
    link = g["data"]["attributes"].get("publicLink")
    if link:
        print(f"\n    {link}\n")
        print("    Live for new testers only once Beta App Review approves the build.")
    else:
        print("    not issued yet — Apple mints it shortly after the group is created")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument(
        "--submit",
        action="store_true",
        help="also submit the builds for Beta App Review (sends them to Apple)",
    )
    args = ap.parse_args()

    ensure_beta_app_localization()
    ensure_review_details()
    group_id = ensure_public_group()
    builds = newest_builds()
    set_whats_new(builds)
    attach(group_id, builds)
    if args.submit:
        submit_for_review(builds)
    else:
        print("\n==> NOT submitted for review (re-run with --submit when ready)")
    show_link(group_id)


if __name__ == "__main__":
    main()
