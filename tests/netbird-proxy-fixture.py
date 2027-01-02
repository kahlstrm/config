"""Synthetic HTTP app and clients for the isolated NetBird VM lab."""
import asyncio
from socket import getaddrinfo
import ssl
import sys
import time
from unittest.mock import patch
from urllib.parse import urljoin, urlsplit

import aiohttp
from aiohttp import web
import requests
from bs4 import BeautifulSoup


async def socket(request):
    ws = web.WebSocketResponse()
    await ws.prepare(request)
    async for msg in ws:
        await ws.send_str("reply:" + msg.data)
    return ws


async def stream(request):
    response = web.StreamResponse()
    await response.prepare(request)
    await response.write(b"first\n")
    await asyncio.wait_for(request.app["ack"].wait(), 10)
    await response.write(b"last\n")
    return response


async def confirm(request):
    request.app["ack"].set()
    return web.Response(text="ok")


async def identity(request):
    return web.json_response({
        "user": request.headers.get("X-NetBird-User"),
        "groups": request.headers.get("X-NetBird-Groups"),
    })


def serve():
    app = web.Application()
    app["ack"] = asyncio.Event()
    app.add_routes([
        web.get("/", lambda request: web.Response(text="lan-alpha")),
        web.get("/identity", identity),
        web.get("/media", lambda request: web.FileResponse("/etc/lab-media")),
        web.get("/socket", socket),
        web.get("/stream", stream),
        web.get("/ack", confirm),
    ])
    web.run_app(app, host="10.1.1.61", port=9100, access_log=None)


async def applications():
    tls = ssl.create_default_context(cafile="/run/lab-ca.crt")
    async with aiohttp.ClientSession(
        "https://shared.alpha.example.test",
        connector=aiohttp.TCPConnector(ssl=tls),
        headers={"X-Lab": "fixture-only"},
        timeout=aiohttp.ClientTimeout(total=15),
        raise_for_status=True,
    ) as client:
        async with client.get("/media", headers={"Range": "bytes=3-7"}) as res:
            assert res.status == 206 and await res.read() == b"34567"
            assert res.headers["Content-Range"] == "bytes 3-7/10"
        for attempt in range(2):
            async with client.ws_connect("/socket") as ws:
                for n in range(3):
                    payload = f"{attempt}-{n}"
                    await ws.send_str(payload)
                    assert await ws.receive_str(timeout=5) == "reply:" + payload
        # The last chunk depends on the client observing the first.
        async with client.get("/stream") as res:
            assert await res.content.readline() == b"first\n"
            async with client.get("/ack") as ack:
                assert await ack.text() == "ok"
            assert await res.read() == b"last\n"
    print("application probes passed")


def login():
    # Normal interactive sign-in against the lab's own embedded issuer.
    issuer = "https://netbird.kalski.xyz"
    app = "https://login.alpha.example.test/"
    client = requests.Session()
    client.verify = "/run/lab-trust.crt"

    def check(response):
        print("OIDC lab", response.status_code, urlsplit(response.url).path)
        assert response.status_code == 200
        return BeautifulSoup(response.content, "html.parser")

    response = client.get(app, timeout=10)
    page = check(response)
    if not page.select_one("input[type=password]"):
        local = page.select_one('a[href*="/local"]')
        assert local, [urlsplit(a.get("href", "")).path for a in page.select("a")]
        response = client.get(urljoin(response.url, local["href"]), timeout=10)
        page = check(response)
    form = page.select_one("input[type=password]").find_parent("form")
    target = urljoin(response.url, form.get("action", ""))
    assert target.startswith(issuer + "/oauth2/")
    fields = {i["name"]: i.get("value", "") for i in form.select("input[name]")}
    fields.update(login="admin@kalski.xyz", password="TestPass123!@#")
    result = client.post(target, data=fields, timeout=35)
    check(result)
    assert result.url == app and result.text == "lan-alpha"
    assert client.get(app, allow_redirects=False, timeout=5).text == "lan-alpha"
    print("OIDC lab sign-in passed")


class Jellyfin:
    def __init__(self, base, device):
        self.base = base
        self.client = requests.Session()
        if base.startswith("https:"):
            self.client.verify = "/run/lab-ca.crt"
        self.client.headers["Authorization"] = (
            f'MediaBrowser Client="VM lab", Device="{device}", DeviceId="{device}", Version="1.0"'
        )

    def call(self, path, body=None, *, status=None, **options):
        response = self.client.request(
            "GET" if body is None else "POST", self.base + path, json=body,
            allow_redirects=False, timeout=15, **options,
        )
        if status is not None:
            assert response.status_code == status, (path, response.status_code)
        else:
            response.raise_for_status()
        return response

    def login(self, name):
        user = self.call("/Users/AuthenticateByName", {"Username": name, "Pw": "lab-only-password"}).json()
        self.client.headers["Authorization"] += f', Token="{user["AccessToken"]}"'

    def videos(self):
        return self.call("/Items?recursive=true&includeItemTypes=Video").json()["Items"]


def setup_jellyfin(directory):
    api = Jellyfin("http://127.0.0.1:8096", "setup")
    api.call("/Startup/User", {"Name": "owner", "Password": "lab-only-password"})
    api.call("/Startup/Complete", {})
    api.login("owner")
    api.call("/Library/VirtualFolders?name=Lab&collectionType=homevideos&refreshLibrary=false", {
        "LibraryOptions": {"PathInfos": [{"Path": directory}], "EnableRealtimeMonitor": False}
    })
    api.call("/Users/New", {"Name": "viewer", "Password": "lab-only-password"})
    api.call("/Library/Refresh", {})
    for _ in range(60):
        if api.videos():
            return
        time.sleep(1)
    raise RuntimeError("Jellyfin did not index the sample video")


def play_jellyfin(url, device):
    api = Jellyfin(url, device)
    api.call("/Items", status=401)
    api.login("viewer")
    item, = api.videos()
    path = f'/Videos/{item["Id"]}/stream?static=true'
    video = api.call(path, status=200).content
    assert len(video) > 1024 and video[4:8] == b"ftyp"
    chunk = api.call(path, status=206, headers={"Range": "bytes=128-639"})
    assert chunk.content == video[128:640]
    assert chunk.headers["Content-Range"] == f"bytes 128-639/{len(video)}"
    api.call("/Sessions/Logout", {}, status=204)
    print("Jellyfin lab sign-in, direct play, seek and logout passed")


if sys.argv[1] == "jellyfin-setup":
    setup_jellyfin(sys.argv[2])
elif sys.argv[1] == "jellyfin-play":
    url, device, *addresses = sys.argv[2:]
    if addresses:
        # Equivalent to curl --resolve for this process only. Keep the
        # original Host header, TLS server name and certificate checks.
        def resolve(host, *args, **kwargs):
            target = addresses[0] if host == urlsplit(url).hostname else host
            return getaddrinfo(target, *args, **kwargs)

        with patch("socket.getaddrinfo", resolve):
            play_jellyfin(url, device)
    else:
        play_jellyfin(url, device)
elif sys.argv[1] == "serve":
    serve()
elif sys.argv[1] == "applications":
    asyncio.run(applications())
else:
    login()
