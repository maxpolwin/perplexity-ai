"""Temporary probe: where nature.com's account and sign-in URLs land for a signed-out browser."""
import http.cookiejar
import re
import urllib.parse
import urllib.request

UA = ("Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 "
      "(KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1")
jar = http.cookiejar.CookieJar()
opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))


def get(url: str) -> tuple[int, str, str]:
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "text/html"})
    try:
        r = opener.open(req, timeout=25)
        return r.status, r.geturl(), r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.geturl(), e.read().decode("utf-8", "replace")


def show(url: str) -> str:
    code, final, html = get(url)
    title = re.search(r"<title[^>]*>(.*?)</title>", html, re.S | re.I)
    forms = re.findall(r'<form[^>]*action="([^"]*)"', html, re.I)[:3]
    pw = "password" in html.lower()
    print(f"== {url}\n   {code} final={final}\n   title={title.group(1).strip()[:90] if title else None!r} password_field={pw} forms={forms}")
    return html


home = show("https://www.nature.com/")
links = sorted(set(re.findall(r'href="([^"]+)"[^>]*>\s*(?:<[^>]+>\s*)*(?:Log ?in|Sign ?in|My Account|Login)', home, re.I)))
links += sorted(set(re.findall(r'href="([^"]*(?:idp\.nature|mylogin|login|my-account)[^"]*)"', home, re.I)))
print("Homepage login/account links:", [l.replace("&amp;", "&") for l in links][:15])
for u in ["https://www.nature.com/my-account",
          "https://www.nature.com/nams/svc/myaccount",
          "https://idp.nature.com/auth/personal/springernature?redirect_uri=https://www.nature.com/",
          "https://idp.nature.com/auth/personal/springernature?redirect_uri=https%3A%2F%2Fwww.nature.com%2Fmy-account"]:
    show(u)
for l in links[:4]:
    show(urllib.parse.urljoin("https://www.nature.com/", l.replace("&amp;", "&")))
print("cookie domains:", sorted({c.domain for c in jar}))
