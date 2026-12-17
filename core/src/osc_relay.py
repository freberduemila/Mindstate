"""OSC relay: WebSocket (from the Colab camera page) -> UDP OSC (to SuperCollider).

Run this on the computer that runs SuperCollider *and* the browser with the Colab page:

    pip install websockets python-osc
    python osc_relay.py

Options: --sc-host 127.0.0.1  --sc-port 57120  --ws-port 8765

Safari (and any browser that blocks plain ws:// from an https page) needs a secure
connection with a certificate your computer trusts. One-time setup on a Mac:

    brew install mkcert
    mkcert -install
    mkcert -cert-file localhost.pem -key-file localhost-key.pem localhost 127.0.0.1 ::1

then run:

    python osc_relay.py --cert localhost.pem --key localhost-key.pem

and use RELAY_URL = "wss://localhost:8765" in the notebook (cell 13).
"""
import argparse
import asyncio
import json
import ssl

import websockets
from pythonosc.udp_client import SimpleUDPClient

ap = argparse.ArgumentParser()
ap.add_argument("--sc-host", default="127.0.0.1")
ap.add_argument("--sc-port", type=int, default=57120)   # sclang's default OSC port
ap.add_argument("--ws-port", type=int, default=8765)
ap.add_argument("--cert", help="TLS certificate (PEM); with --key, serves wss:// instead of ws://")
ap.add_argument("--key", help="TLS private key (PEM)")
args = ap.parse_args()

sc = SimpleUDPClient(args.sc_host, args.sc_port)


async def handler(ws):
    print("page connected")
    try:
        async for raw in ws:
            try:
                sent = 0
                for address, osc_args in json.loads(raw):
                    if address.startswith("/song/"):    # only forward the song protocol
                        sc.send_message(address, osc_args)
                        sent += 1
                        if address == "/song/begin":
                            print(f"song {osc_args[0]}: {osc_args[1]}, key {osc_args[2]} "
                                  f"{osc_args[3]}, {osc_args[4]} BPM, {osc_args[6]} notes")
                print(f"  -> {sent} OSC messages to {args.sc_host}:{args.sc_port}")
            except Exception as e:                      # never die on a bad payload
                print("ignored bad payload:", e)
    except websockets.ConnectionClosed:
        pass                                            # tab closed / page reloaded
    print("page disconnected")


async def main():
    tls = None
    if args.cert:
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.load_cert_chain(args.cert, args.key)
    scheme = "wss" if tls else "ws"
    async with websockets.serve(handler, "localhost", args.ws_port, ssl=tls):
        print(f"Listening on {scheme}://localhost:{args.ws_port}  ->  UDP {args.sc_host}:{args.sc_port}")
        await asyncio.Future()


if __name__ == "__main__":
    asyncio.run(main())
