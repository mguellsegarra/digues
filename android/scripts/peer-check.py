#!/usr/bin/env python3
"""Check an Android test exchange using the repository's isolated test-peer environment."""

import argparse
import os
import runpy
import sys
from pathlib import Path


def check(value, reason):
    if not value:
        raise SystemExit(reason)


def poll(peer, account, chat, action):
    incoming = [s for s in peer["history"](chat) if s.from_id != peer["SELF"] and s.view_type == "Webxdc"]
    message = next((s.message for s in reversed(incoming) if s.file_name and s.file_name.startswith("digues-poll")), None)
    check(message is not None, "No received poll in the test chat")
    info = message.get_webxdc_info()
    check(info.get("sourceCodeUrl") == "https://digues.me/apps/poll", "Unexpected poll origin")
    actions = [update["payload"] for update in message.get_webxdc_status_updates()]
    create = next((p for p in actions if p.get("t") == "create"), None)
    check(create and create["q"] == "On ens trobem dissabte?" and not create["anon"], "Unexpected test poll")
    votes = {p["voter"]: p["ids"] for p in actions if p.get("t") == "vote"}
    check(votes.get(create["creator"]) == ["o1"], "The Android vote is missing")
    print("Received poll and the Android vote for option 1")
    if action == "roundtrip":
        history = [p["t"] for p in actions if p.get("voter") == create["creator"]]
        check(history[-3:] == ["vote", "retract", "vote"], "Missing updates from the Android app")
        check(votes.get(info["selfAddr"]) == ["o2"], "The peer vote is missing")
        print("Verified the Android native vote, the Webxdc retraction and the new vote")
    if action == "vote" and info["selfAddr"] not in votes:
        payload = {"v": 1, "t": "vote", "voter": info["selfAddr"], "name": "Test Peer", "ids": ["o2"]}
        message.send_webxdc_status_update({"payload": payload, "summary": "2 votes"}, "")
        peer["wait_sent"](account)
        print("Sent option 2 to the Android profile")


def outbound(peer, account, chat):
    messages = peer["history"](chat)
    sent = [s for s in messages if s.from_id != peer["SELF"]]
    quoted = next((s for s in sent if "Acabo d’arribar" in s.text), None)
    check(quoted is not None and quoted.quote and "Hola, Ada!" in quoted.quote["text"], "Missing quoted reply")
    check(any(s.text == "Sortim a les set" and s.is_edited for s in sent), "Missing edit")
    check(any("Girona, dissabte" in s.text and s.is_forwarded for s in sent), "Missing forward")
    check(any(s.view_type == "Image" and s.text == "Una altra vista del riu" and s.file for s in sent), "Missing photo")
    check(any(s.view_type == "Voice" and s.file and Path(s.file).stat().st_size > 1000 for s in sent), "Missing voice note")
    place = next((s for s in sent if s.has_location), None)
    check(place is not None, "Missing place")
    points = account._rpc.get_locations(account.id, chat.id, None, 0, 0)
    check(any(abs(p["latitude"] - 41.98249) < .0001 and abs(p["longitude"] - 2.82349) < .0001
              for p in points), "Wrong coordinates")
    rich = next(s for s in messages if s.from_id == peer["SELF"] and "Girona, dissabte" in s.text)
    check(rich.reactions and any(r["emoji"].startswith("❤") for r in rich.reactions["reactions"]), "Missing reaction")
    print("Verified reply, edit, forward, photo, voice, location coordinates and reaction from Android")


def album(peer, chat):
    sent = [s for s in peer["history"](chat) if s.from_id != peer["SELF"] and s.view_type == "Image"]
    index = next((i for i, s in enumerate(sent) if s.text == "La posta de sol, abans i després"), 0)
    check(index > 0, "Missing two-photo caption")
    crop, original = sent[index-1:index+1]
    check(not crop.text and crop.file and original.file, "Expected two images and one caption")
    check(crop.dimensions_width == crop.dimensions_height > 0, "The crop did not arrive as a square")
    check(original.dimensions_width > original.dimensions_height > 0, "The original lost its landscape aspect")
    for item in (crop, original):
        data = Path(item.file).read_bytes()
        check(data.startswith(b"\xff\xd8") and b"Exif\x00\x00" not in data, "Expected JPEG without Exif")
    print(f"Received {crop.dimensions_width}x{crop.dimensions_height} crop and "
          f"{original.dimensions_width}x{original.dimensions_height} original with one caption and no EXIF")


def live_location(account, chat):
    points = account._rpc.get_locations(account.id, chat.id, None, 0, 0)
    live = [p for p in points if not p.get("isIndependent", p.get("is_independent", True))]
    trail = [(41.98249, 2.82349), (41.98310, 2.82437), (41.98408, 2.82494)]
    reached = [any(abs(p["latitude"] - lat) < .0001 and abs(p["longitude"] - lon) < .0001
                   for p in live) for lat, lon in trail]
    print(f"Received {len(live)} live updates, covering {sum(reached)}/{len(trail)} test locations "
          f"{[i+1 for i, seen in enumerate(reached) if seen]}")
    check(all(reached), "Waiting for the rest of the live route")


async def video_call(peer, account, chat, outgoing, relay_only):
    """Send real fixture frames both ways. Muting Android asks this peer to hide its video and mic."""
    import asyncio
    import json
    from aiortc import RTCConfiguration, RTCIceServer, RTCPeerConnection, RTCSessionDescription
    from aiortc.contrib.media import MediaPlayer
    from aiortc.mediastreams import MediaStreamError
    from aiortc.sdp import candidate_from_sdp
    from queue import Empty

    rpc = account._rpc
    queue = rpc.get_queue(account.id)
    servers = [RTCIceServer(**server) for server in json.loads(rpc.ice_servers(account.id))]
    pc = RTCPeerConnection(RTCConfiguration(iceServers=servers))
    ice = pc.createDataChannel("iceTrickling", negotiated=True, id=1)
    muted = pc.createDataChannel("mutedState", negotiated=True, id=3)
    player = MediaPlayer(str(peer["HERE"] / "fixtures/video.mp4"), loop=True)
    pc.addTrack(player.audio)
    pc.addTrack(player.video)
    frames = {"audio": 0, "video": 0}
    readers = []
    states = []
    candidates = []
    streaming = asyncio.Event()
    message = None
    ended = False

    async def signal(*kinds, timeout=90):
        loop = asyncio.get_running_loop()
        deadline = loop.time() + timeout
        while (remaining := deadline - loop.time()) > 0:
            try:
                event = await asyncio.to_thread(queue.get, True, remaining)
            except Empty:
                break
            if (event["kind"] in kinds and event.get("chat_id") == chat.id
                    and (message is None or message == event.get("msg_id"))):
                return event
        raise TimeoutError("No matching call event in the test chat")

    async def remote(sdp, kind):
        for line in sdp.splitlines():
            if line.startswith("a=candidate:"):
                candidates.append(candidate_from_sdp(line.removeprefix("a=candidate:")).type)
        if relay_only:
            check(candidates and set(candidates) == {"relay"}, "Expected a TURN-only Android session description")
        await pc.setRemoteDescription(RTCSessionDescription(sdp, kind))

    @ice.on("message")
    async def candidate(message):
        body = json.loads(message)
        if body.get("candidate"):
            value = candidate_from_sdp(body["candidate"].removeprefix("candidate:"))
            candidates.append(value.type)
            value.sdpMid = body.get("sdpMid")
            value.sdpMLineIndex = body.get("sdpMLineIndex")
            await pc.addIceCandidate(value)

    def toggle(enabled):
        muted.send(json.dumps({"audioEnabled": enabled, "videoEnabled": enabled}))

    @muted.on("open")
    def connected():
        toggle(True)

    @muted.on("message")
    async def state(message):
        status = json.loads(message)
        control = (status["audioEnabled"], status["videoEnabled"])
        states.append(control)
        print(f"Android audio={control[0]} camera={control[1]}", flush=True)
        if not control[0]:
            # Confirm a sustained camera stream before the UI restores the peer and hangs up.
            await streaming.wait()
        if states[-1] == control and muted.readyState == "open":
            toggle(control[0])

    async def consume(track):
        try:
            while True:
                await track.recv()
                frames[track.kind] += 1
                if frames["video"] >= 30 and frames["audio"] >= 8:
                    streaming.set()
        except MediaStreamError:
            return

    @pc.on("track")
    def receive(track):
        readers.append(asyncio.create_task(consume(track)))

    @pc.on("connectionstatechange")
    def changed():
        print(f"Video connection {pc.connectionState}", flush=True)

    try:
        if outgoing:
            await pc.setLocalDescription(await pc.createOffer())
            message = rpc.place_outgoing_call(account.id, chat.id, pc.localDescription.sdp, True)
            print("Sent a video call to the Android test chat", flush=True)
            answer = await signal("OutgoingCallAccepted", "CallEnded")
            ended = answer["kind"] == "CallEnded"
            check(not ended, "The video call ended before the answer")
            await remote(answer["accept_call_info"], "answer")
        else:
            print("Waiting for a video call from the Android test chat", flush=True)
            offer = await signal("IncomingCall")
            check(offer["has_video"], "Expected a video offer")
            message = offer["msg_id"]
            await remote(offer["place_call_info"], "offer")
            await pc.setLocalDescription(await pc.createAnswer())
            rpc.accept_incoming_call(account.id, message, pc.localDescription.sdp)
        await signal("CallEnded", timeout=140)
        ended = True
        print(f"Received {frames['audio']} audio and {frames['video']} video frames", flush=True)
        check(streaming.is_set(), "Missing audio or video from Android")
        if relay_only:
            check(set(candidates) == {"relay"}, "Non-relayed candidate sent by Android")
            print(f"Verified {len(candidates)} Android ICE candidates, all relayed")
        check((True, True) in states and (False, True) in states and states[-1] == (True, True),
              "Missing camera, mute or unmute updates from Android")
    finally:
        try:
            if message and not ended:
                rpc.end_call(account.id, message)
        finally:
            await pc.close()
            player.audio.stop()
            player.video.stop()
            await asyncio.gather(*readers)


def run():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["poll", "vote", "roundtrip", "outbound", "album", "live", "video-place", "video-answer"])
    parser.add_argument("--relay-only", action="store_true", help="Require only TURN candidates from Digues during a video call")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2]
    script = Path(os.environ.get("PEER", root / "scripts/test-peer/peer")).resolve()
    data = Path(os.environ.get("PEER_DATA", "")).resolve()
    check(data == Path("/tmp/digues-android-peer").resolve() and (data / "state.json").exists(), "Join a test profile first")
    python = script.parents[2] / "core-build/test-peer-venv/bin/python"
    if Path(sys.prefix).resolve() != python.parent.parent.resolve():
        os.execv(python, [str(python), __file__, *sys.argv[1:]])
    peer = runpy.run_path(str(script))
    with peer["lock_data_dir"](), open(os.devnull, "w") as log, peer["Rpc"](
        data / "accounts", rpc_server_path=peer["SERVER"], stderr=log
    ) as rpc:
        account = peer["DeltaChat"](rpc).get_all_accounts()[0]
        check(account.get_config("displayname") == "Test Peer", "Expected the dedicated test peer")
        account.start_io()
        rpc.wait_for_all_work_done(account.id)
        chat = account.get_chat_by_id(peer["saved_chat"]())
        contact = chat.get_contacts()[0].get_snapshot()
        check(contact.e2ee_avail and contact.display_name == "Ada Digues", "Expected the encrypted Android test chat")
        if args.action in ("video-place", "video-answer"):
            import asyncio
            asyncio.run(video_call(peer, account, chat, args.action == "video-place", args.relay_only))
        elif args.action == "outbound":
            outbound(peer, account, chat)
        elif args.action == "album":
            album(peer, chat)
        elif args.action == "live":
            live_location(account, chat)
        else:
            poll(peer, account, chat, args.action)


if __name__ == "__main__":
    run()
