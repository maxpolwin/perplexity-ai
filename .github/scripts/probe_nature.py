"""Temporary probe: which nature.com URLs serve the account / sign-in pages today."""
import re
import urllib.error
import urllib.request

UA = ("Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 "
      "(KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1")


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


opener = urllib.request.build_opener(NoRedirect)


def chain(url: str, hops: int = 8) -> None:
    print(f"== {url}")
    for _ in range(hops):
        req = urllib.request.Request(url, headers={"User-Agent": UA})
        try:
            r = opener.open(req, timeout=20)
            print(f"   {r.status} {url}")
            return
        except urllib.error.HTTPError as e:
            loc = e.headers.get("Location")
            print(f"   {e.code} {url} -> {loc}")
            if not loc or e.code not in (301, 302, 303, 307, 308):
                return
            url = urllib.parse.urljoin(url, loc)
        except Exception as e:  # noqa: BLE001
            print(f"   ERR {type(e).__name__}: {e}")
            return


html = urllib.request.urlopen(urllib.request.Request("https://www.nature.com/", headers={"User-Agent": UA}), timeout=20).read().decode("utf-8", "replace")
links = sorted(set(re.findall(r'href="([^"]*(?:login|log-in|signin|sign-in|account|idp\.|auth)[^"]*)"', html, re.I)))
print("Homepage sign-in/account links:")
for l in links[:30]:
    print("  ", l.replace("&amp;", "&"))
for u in ["https://www.nature.com/nams/svc/myaccount",
          "https://www.nature.com/my-account",
          "https://idp.nature.com/auth/personal/springernature?redirect_uri=https://www.nature.com/"]:
    chain(u)
for l in links[:6]:
    chain(urllib.parse.urljoin("https://www.nature.com/", l.replace("&amp;", "&")))
