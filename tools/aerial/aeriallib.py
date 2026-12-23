"""What aerial-helper and lares-netwatch share: the connectivity check. Stdlib only."""


def http_check(url):
    """GET with NO redirect following: 200 + the NetworkManager body is online; a 3xx is a portal; else a failure."""
    import http.client
    import urllib.parse
    u = urllib.parse.urlsplit(url)
    cls = http.client.HTTPSConnection if u.scheme == "https" else http.client.HTTPConnection
    conn = cls(u.hostname, u.port, timeout=5)
    try:
        conn.request("GET", (u.path or "/") + ("?" + u.query if u.query else ""), headers={"User-Agent": "lares-aerial", "Connection": "close"})
        r = conn.getresponse()
        body = r.read(2048).decode("utf-8", "replace")
        if r.status == 200 and "NetworkManager is online" in body:
            return ("online", "", "")
        if 300 <= r.status < 400:
            return ("portal", "", r.getheader("Location", "") or "")
        return ("other", "HTTP %d" % r.status if r.status != 200 else "unexpected answer", "")
    finally:
        conn.close()
