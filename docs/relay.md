# Relay and pairing

How a phone reaches Max's one Dou from anywhere, and how it is paired. Asked for by Max on 2026-11-19 ("我觉得有个中转服务器还是挺重要的，我有台 aws 的机器刚好闲置 … 搞上"), after the connect screen asked him to type an address and paste a token ("你这个上来的连接好吐，paseo 怎么做的"). Modelled on Paseo's pairing and relay (`docs/competitors.md`).

## What Max does

1. On any device that has Dou, open 设备 and choose ＋. A QR code appears.
2. Scan it with the phone (the system camera opens the app, or the app's own scanner). The phone is paired.

From then on the phone reaches Dou directly on the home network and through the relay everywhere else, without Max choosing.

## Shape

```
phone ──wss──▶ relay.yourdou.com (Lightsail, Singapore) ◀──wss── Dou service (Mac mini, connects out)
      └──────────── end-to-end encrypted; the relay forwards opaque frames ────────────┘
phone ──http──▶ 10.0.0.2:8686 (home network, unchanged)
```

- **The relay is a dumb pipe.** It knows Dou by an ID and forwards frames between Dou and each phone connection. It cannot read or forge them. It keeps nothing.
- **Dou connects out**, so the Mac mini opens no port to the internet. It reconnects with backoff when the connection drops.
- **One interface.** Over the relay the phone makes the same calls as over HTTP (`docs/apps.md`): requests with a response, and the event stream. The service answers both from the same routes.

## Keys and the pairing link

The service keeps, in its private state (`relay.json`, mode 600):

- an Ed25519 key pair: Dou's identity at the relay. Dou's relay ID is the first 16 bytes of SHA-256 of its public key, in hex.
- an X25519 key pair: the static key phones encrypt to.

The pairing link, shown as the QR code:

```
dou://pair?relay=wss://relay.yourdou.com&id=<relay id>&key=<X25519 public key, base64url>&lan=http://10.0.0.2:8686&token=<link token>
```

It is a password: whoever has it can talk to Dou. A device that opens it gets a token of its own and keeps that instead ([apps](apps.md)). Removing any device changes the link, so a link seen earlier opens nothing, and closes the removed device's channel.

## Relay protocol

WebSocket, binary frames.

- **Dou registers**: `GET /dou/<id>`. The relay sends a 32-byte random challenge; Dou answers with its Ed25519 public key (32 bytes) and the signature of the challenge (64 bytes). The relay checks that the key hashes to `<id>` and the signature verifies, then makes this socket Dou's (closing an older one with the same ID).
- **A phone connects**: `GET /phone/<id>`. Refused (close 4004) when that Dou is not connected. The relay numbers the connection with a 32-bit channel.
- **Forwarding**: a frame from a phone reaches Dou prefixed with its 4-byte channel; a frame from Dou is routed by its prefix, which is removed. A one-byte frame 0xFF closes a channel: Dou gets one (prefixed) when a phone leaves, and sends one to drop a phone whose frame did not open. When Dou leaves, every phone of that ID is closed.
- **Keepalive**: every 25 s the relay pings each socket and sends it an empty frame; a socket that missed the last ping is dropped, and a side that hears nothing for 70 s reconnects. Empty frames carry nothing and are ignored.
- **Limits**: frames up to 16 MiB (a snapshot is one frame); at most 8 phone connections per Dou and 20 connections per address; a side whose frames queue past 64 MiB (several whole frames) is cut off.

## End-to-end encryption

Noise NK in spirit, built from what all three platforms have natively (X25519, HKDF-SHA256, ChaCha20-Poly1305):

1. The phone sends `e` (a fresh X25519 public key, 32 bytes).
2. Dou answers with its own fresh `e'` (32 bytes).
3. Both compute `k = HKDF-SHA256(salt: "dou-relay-1", ikm: DH(e, Dou's static) ‖ DH(e, e'), info: "", 64 bytes)`. The first 32 bytes key phone→Dou, the last 32 key Dou→phone.
4. Every later frame is `ChaCha20-Poly1305(key, nonce: 12-byte big-endian counter, starting at 0 per direction)`. A frame that fails to open closes the connection.

Only the holder of Dou's static key can derive `k`, so the phone knows it talks to Dou. Dou's fresh `e'` means a recorded session replayed by the relay derives different keys and fails. The phone proves itself with its token inside the encrypted channel, as it does over HTTP.

## Messages inside the channel

JSON, one per frame:

- request: `{ "id": 1, "method": "POST", "path": "/v1/messages", "token": "…", "body": { "text": "…" } }`
- response: `{ "id": 1, "status": 200, "body": { … } }`
- event stream: a request for `GET /v1/events`; its response is `{ "id": n, "status": 200 }`, then `{ "id": n, "event": "item", "data": { … } }` for each event, until the channel closes.

## Choosing the way in

The apps try the home address first (2 s timeout); when it does not answer they use the relay, and try home again on the next reconnect. Surge Ponte keeps working for the iPhone, but the apps no longer need it.
