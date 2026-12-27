#!/usr/bin/python3
"""Takes Azure's Bastion away once nobody has been connected for ten minutes (tcm KAT-688 FR6).

A command on the founder's Mac makes a Bastion for each visit, and a Mac that is closed can't
take it away again. This machine can: every connection through Bastion ends at its port 22.
way-in-bastion.timer runs this every two minutes. It needs Python's standard library alone.

The one right the machine has in Azure is to see and remove a Bastion in the environment's
group, and an address in a small group of its own. Its sign-in comes from its host.
"""

import argparse
import json
import pathlib
import ssl
import subprocess
import time
import urllib.error
import urllib.parse
import urllib.request

QUIET = 10 * 60
# Between two looks further apart than this a Bastion can go and another one come.
UNSEEN = 5 * 60


class Azure:
    """As much of Azure as this needs: a sign-in, and to see and remove one thing by its id."""

    def __init__(self, management="https://management.azure.com", metadata="http://169.254.169.254"):
        self.management, self.metadata = management, metadata
        self.tls = ssl.create_default_context()
        self.tls.minimum_version = ssl.TLSVersion.TLSv1_3
        # No proxy from the environment: the sign-in goes to Azure and to nobody else.
        self.opener = urllib.request.build_opener(
            urllib.request.ProxyHandler({}), urllib.request.HTTPSHandler(context=self.tls)
        )

    def _open(self, url, method="GET", **headers):
        with self.opener.open(urllib.request.Request(url, method=method, headers=headers), timeout=20) as answer:
            body = answer.read()
        return json.loads(body) if body else None

    def _ask(self, method, resource_id):
        # The host answers this address itself, over plain HTTP. Azure has no other, and it never
        # leaves the host.
        who = urllib.parse.urlencode({"api-version": "2018-02-01", "resource": "https://management.azure.com/"})
        token = self._open(f"{self.metadata}/metadata/identity/oauth2/token?{who}", Metadata="true")["access_token"]
        try:
            return self._open(
                f"{self.management}{resource_id}?api-version=2024-05-01", method, Authorization=f"Bearer {token}"
            )
        except urllib.error.HTTPError as error:
            with error:
                if error.code == 404:
                    return None
                raise RuntimeError(f"{error.code} {error.read(1000).decode(errors='replace')}".strip()) from None

    def see(self, resource_id):
        return self._ask("GET", resource_id)

    def remove(self, resource_id):
        self._ask("DELETE", resource_id)


def somebody_is_connected():
    """Anybody at port 22, signed in or not. A question that fails is no answer."""
    ss = ["ss", "-Hnt", "state", "established", "( sport = :22 )"]
    return bool(subprocess.run(ss, check=True, capture_output=True, text=True, timeout=20).stdout.strip())


def made(thing):
    """The visit it was made for: the command gives a Bastion and its address the same mark."""
    return (thing.get("tags") or {}).get("made", "")


def look(azure, bastion_id, address_id, connected, now, note):
    """One look. Returns the note for the next one, and what to write in the log, if anything."""

    def quiet_for_long_enough(what):
        """Ten minutes, all of them seen, since this was first found with nobody connected."""
        if note.get("what") != what or now - note["looked"] > UNSEEN:
            note.update(what=what, since=now)
        note["looked"] = now
        return now - note["since"] >= QUIET

    if connected():
        return {}, None
    removed_by_us = {k: v for k, v in note.items() if k == "removed"}

    bastion = azure.see(bastion_id)
    if bastion:
        condition = bastion["properties"]["provisioningState"]
        if condition == "Deleting":
            return removed_by_us, None
        if condition not in ("Succeeded", "Failed"):
            return {}, None
        if not quiet_for_long_enough("bastion"):
            return note, None
        azure.remove(bastion_id)
        return {"removed": made(bastion)}, "Nobody has been connected for ten minutes. Azure removes Bastion."

    address = azure.see(address_id)
    if not address:
        return {}, None
    if address["properties"].get("ipConfiguration"):  # something holds it still
        return removed_by_us, None
    # Its Bastion went by our hand, so nothing waits for it. Any other may have been made a
    # moment ago, for a Bastion that is about to be.
    if note.get("removed") != made(address) and not quiet_for_long_enough("address"):
        return note, None
    azure.remove(address_id)
    return {}, "Its address goes too."


def run(azure, bastion_id, address_id, state, connected, now):
    """One look, with the note of the last one in a file that a restart empties."""
    try:
        note = json.loads(state.read_text())
    except (FileNotFoundError, ValueError):
        note = {}
    try:
        note, said = look(azure, bastion_id, address_id, connected, now, note)
    except Exception as error:  # whatever it was, the next look is in two minutes
        said = f"Nothing was removed: {error}"
    state.write_text(json.dumps(note))
    if said:
        print(said, flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__.partition("\n")[0])
    parser.add_argument("--bastion", required=True, help="the Bastion's full id")
    parser.add_argument("--address", required=True, help="its address's full id")
    parser.add_argument("--state", required=True, type=pathlib.Path, help="where the note between two looks is kept")
    given = parser.parse_args()
    # It goes on while the machine is paused, unlike the usual clock.
    now = time.clock_gettime(getattr(time, "CLOCK_BOOTTIME", time.CLOCK_MONOTONIC))
    run(Azure(), given.bastion, given.address, given.state, somebody_is_connected, now)


if __name__ == "__main__":
    main()
