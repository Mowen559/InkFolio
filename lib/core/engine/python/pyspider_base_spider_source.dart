/// 内置 Python TVBox BaseSpider 基类模板（中立白盒协议，无任何业务规则）
class PySpiderBaseSpiderSource {
  PySpiderBaseSpiderSource._();

  static const String source = r'''# -*- coding: utf-8 -*-
import sys, os, re, json, types, ssl
import urllib.request, urllib.parse

class _FallbackResponse:
    def __init__(self, content, status_code=200, headers=None, url=""):
        self.content = content or b""
        self.status_code = status_code
        self.headers = headers or {}
        self.url = url
        self.encoding = "utf-8"

    @property
    def text(self):
        try:
            return self.content.decode(self.encoding or "utf-8", errors="replace")
        except Exception:
            return self.content.decode("utf-8", errors="replace")

    def json(self):
        return json.loads(self.text)

class BaseSpider:
    def init(self, extend=""):
        self.extend = extend

    def getName(self):
        return self.__class__.__name__

    def getDependence(self):
        return []

    def setExtendInfo(self, extend):
        self.extend = extend

    def isVideoFormat(self, url):
        if not url:
            return False
        return bool(re.search(r"\.(?:m3u8|mp4|flv|mkv|avi|ts|mov|webm|mp3|m4a)(?:[?#]|$)", str(url), re.I))

    def manualVideoCheck(self):
        return False

    def destroy(self):
        pass

    def homeContent(self, filter):
        return {"class": [], "list": []}

    def homeVideoContent(self):
        return {"list": []}

    def categoryContent(self, tid, pg, filter, extend):
        return {"list": [], "page": int(pg or 1), "pagecount": 1, "limit": 20, "total": 0}

    def detailContent(self, ids):
        return {"list": []}

    def searchContent(self, key, quick, pg="1"):
        return {"list": []}

    def searchContentPage(self, key, quick, pg="1"):
        import inspect
        fn = self.searchContent
        try:
            params = list(inspect.signature(fn).parameters.values())
            if not any(p.kind == inspect.Parameter.VAR_POSITIONAL for p in params):
                pos = [p for p in params if p.kind in (inspect.Parameter.POSITIONAL_ONLY, inspect.Parameter.POSITIONAL_OR_KEYWORD)]
                return fn(*[key, quick, pg][:len(pos)])
        except (ValueError, TypeError):
            pass
        return fn(key, quick, pg)

    def playerContent(self, flag, id, vipFlags):
        return {"parse": 0, "playUrl": "", "url": str(id or ""), "header": ""}

    def liveContent(self, url):
        return ""

    def action(self, action):
        return ""

    def localProxy(self, param):
        return [200, "text/plain", ""]

    def loadModule(self, name):
        import importlib
        return importlib.import_module(name)

    def loadSpider(self, name):
        return self.loadModule(name).Spider()

    def download(self, path, url):
        resp = self.fetch(url, timeout=30, stream=True)
        with open(path, "wb") as out:
            if hasattr(resp, "iter_content"):
                for chunk in resp.iter_content(65536):
                    if chunk:
                        out.write(chunk)
            else:
                out.write(getattr(resp, "content", b"") or b"")
        return ""

    def fetch(self, url, params=None, cookies=None, headers=None, timeout=10, verify=False, stream=False, allow_redirects=True, **kwargs):
        try:
            import requests, urllib3
            urllib3.disable_warnings(urllib3.exceptions.InsecureRequestWarning)
            rsp = requests.get(url, params=params, cookies=cookies, headers=headers, timeout=timeout, verify=verify, stream=stream, allow_redirects=allow_redirects)
            if not rsp.encoding or rsp.encoding.lower() == "iso-8859-1":
                rsp.encoding = "utf-8"
            return rsp
        except Exception:
            full_url = url
            if params:
                full_url += ("&" if "?" in full_url else "?") + urllib.parse.urlencode(params, doseq=True)
            req_headers = dict(headers or {})
            req_headers.setdefault("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36")
            if cookies:
                req_headers["Cookie"] = "; ".join(f"{k}={v}" for k, v in cookies.items())
            req = urllib.request.Request(full_url, headers=req_headers, method="GET")
            ctx = ssl._create_unverified_context()
            try:
                with urllib.request.urlopen(req, timeout=timeout, context=ctx) as resp:
                    return _FallbackResponse(resp.read(), resp.status, dict(resp.headers), resp.geturl())
            except Exception:
                return _FallbackResponse(b"", 500, {}, full_url)

    def get(self, url, **kwargs):
        return self.fetch(url, **kwargs)

    def head(self, url, **kwargs):
        import requests
        return requests.head(url, verify=kwargs.pop("verify", False), **kwargs)

    def request(self, method, url, **kwargs):
        import requests
        rsp = requests.request(method, url, verify=kwargs.pop("verify", False), **kwargs)
        if not rsp.encoding or rsp.encoding.lower() == "iso-8859-1":
            rsp.encoding = "utf-8"
        return rsp

    def postJson(self, url, data=None, headers=None, **kwargs):
        resp = self.post(url, json=data, headers=headers, **kwargs)
        try:
            return resp.json()
        except Exception:
            return {}

    def getJson(self, url, **kwargs):
        resp = self.fetch(url, **kwargs)
        try:
            return resp.json()
        except Exception:
            return {}

    def post(self, url, params=None, data=None, json=None, cookies=None, headers=None, timeout=10, **kwargs):
        try:
            import requests, urllib3
            urllib3.disable_warnings(urllib3.exceptions.InsecureRequestWarning)
            return requests.post(url, params=params, data=data, json=json, cookies=cookies, headers=headers, timeout=timeout, verify=False)
        except Exception:
            full_url = url
            if params:
                full_url += ("&" if "?" in full_url else "?") + urllib.parse.urlencode(params, doseq=True)
            req_headers = dict(headers or {})
            req_headers.setdefault("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36")
            if cookies:
                req_headers["Cookie"] = "; ".join(f"{k}={v}" for k, v in cookies.items())
            body_bytes = None
            if json is not None:
                import json as _j
                body_bytes = _j.dumps(json).encode("utf-8")
                req_headers["Content-Type"] = "application/json"
            elif isinstance(data, dict):
                body_bytes = urllib.parse.urlencode(data, doseq=True).encode("utf-8")
                req_headers["Content-Type"] = "application/x-www-form-urlencoded"
            elif isinstance(data, (str, bytes)):
                body_bytes = data.encode("utf-8") if isinstance(data, str) else data
            req = urllib.request.Request(full_url, data=body_bytes, headers=req_headers, method="POST")
            ctx = ssl._create_unverified_context()
            try:
                with urllib.request.urlopen(req, timeout=timeout, context=ctx) as resp:
                    return _FallbackResponse(resp.read(), resp.status, dict(resp.headers), resp.geturl())
            except Exception:
                return _FallbackResponse(b"", 500, {}, full_url)

    def html(self, content):
        try:
            from lxml import etree
            return etree.HTML(content or "")
        except Exception:
            return None

    def str2json(self, s):
        return json.loads(s)

    def json2str(self, obj):
        return json.dumps(obj, ensure_ascii=False)

    def regStr(self, reg, src, group=1):
        try:
            m = re.search(reg, str(src or ""))
            return m.group(group) if m else ""
        except Exception:
            return ""

    def cleanText(self, src):
        return re.sub(r"[\r\n\t\s]+", " ", str(src or "")).strip()

    def removeHtmlTags(self, src):
        return re.sub(r"<[^>]+>", "", str(src or ""))

    def getProxyUrl(self, local=True):
        port = getattr(self, "_proxy_port", 19896)
        site_key = getattr(self, "_site_key", "")
        if site_key:
            return f"http://127.0.0.1:{port}/spider-proxy?siteKey={urllib.parse.quote(str(site_key))}"
        return f"http://127.0.0.1:{port}/spider-proxy"

    def log(self, msg):
        sys.stderr.write(f"[Spider] {msg}\n")

Spider = BaseSpider
''';
}
