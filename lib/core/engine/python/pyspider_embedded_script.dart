/// 内置 Python TVBox / Drpy 运行时环境脚手架脚本
///
/// 遵循白盒中立测试器原则，仅内置通用 `base.spider.Spider` 基类与 RPC 调度入口，
/// 绝不包含任何特定站点的爬虫解析规则。
class PySpiderEmbeddedScript {
  PySpiderEmbeddedScript._();

  /// 注入标准 `base.spider` 模块与通用 TVBox BaseSpider 基类
  static const String baseSpiderSource = '''# -*- coding: utf-8 -*-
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
        if not url: return False
        return bool(re.search(r"\\.(?:m3u8|mp4|flv|mkv|avi|ts|mov|webm|mp3|m4a)(?:[?#]|\$)", str(url), re.I))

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
        return self.searchContent(key, quick, pg)

    def playerContent(self, flag, id, vipFlags):
        return {"parse": 0, "playUrl": "", "url": str(id or ""), "header": ""}

    def localProxy(self, param):
        return [200, "text/plain", ""]

    def fetch(self, url, params=None, cookies=None, headers=None, timeout=10, **kwargs):
        try:
            import requests, urllib3
            urllib3.disable_warnings(urllib3.exceptions.InsecureRequestWarning)
            return requests.get(url, params=params, cookies=cookies, headers=headers, timeout=timeout, verify=False)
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
            except Exception as e:
                return _FallbackResponse(b"", 500, {}, full_url)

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
        return re.sub(r"[\\r\\n\\t\\s]+", " ", str(src or "")).strip()

    def removeHtmlTags(self, src):
        return re.sub(r"<[^>]+>", "", str(src or ""))

    def getProxyUrl(self, local=True):
        return "http://127.0.0.1:18000/api/v1/pyspider/proxy"

    def log(self, msg):
        sys.stderr.write(f"[Spider] {msg}\\n")

Spider = BaseSpider
''';

  /// RPC 调度启动器，负责动态挂载 Spider 并执行方法输出 JSON
  static const String entrySource = '''# -*- coding: utf-8 -*-
import sys, os, json, importlib.util

def _ensure_base():
    try:
        cur_dir = os.path.dirname(os.path.abspath(__file__))
    except Exception:
        cur_dir = os.path.dirname(os.path.abspath(sys.argv[0])) if sys.argv and sys.argv[0] else os.path.abspath(os.getcwd())
    if cur_dir not in sys.path:
        sys.path.insert(0, cur_dir)
    try:
        import base.spider
    except ImportError:
        pass
    try:
        import base.htmlParser
    except ImportError:
        import types
        hp = types.ModuleType("base.htmlParser")
        class _FallbackJsoup:
            def __init__(self, host=""): self.host = host
            def test(self, t, s): return True
            def parseHikerToJq(self, p, first=False): return ""
        hp.jsoup = _FallbackJsoup
        sys.modules["base.htmlParser"] = hp

def _load_and_run(payload):
    _ensure_base()
    import urllib.parse
    py_path = payload.get("pyPath") or ""
    method = payload.get("method") or "homeContent"
    args = payload.get("args") or []
    extend = payload.get("extend") or ""

    def _strip_file(p_str):
        if p_str.startswith("file://"):
            p_str = p_str[7:]
            if len(p_str) >= 3 and p_str[0] == "/" and p_str[2] == ":":
                p_str = p_str[1:]
        return p_str

    norm_path = os.path.normpath(_strip_file(py_path))
    if not os.path.exists(norm_path) and py_path:
        unquoted = os.path.normpath(_strip_file(urllib.parse.unquote(py_path)))
        if os.path.exists(unquoted):
            norm_path = unquoted

    if not os.path.exists(norm_path):
        return {"code": "404", "message": f"File not found: {norm_path}", "data": None}

    script_dir = os.path.dirname(norm_path)
    if script_dir not in sys.path:
        sys.path.insert(0, script_dir)
    parent_dir = os.path.dirname(script_dir)
    if parent_dir and parent_dir not in sys.path:
        sys.path.append(parent_dir)
    for cand in [
        os.path.join(script_dir, "libs_py"),
        os.path.join(parent_dir, "libs_py"),
        os.path.join(parent_dir, "chaquopy", "libs_py"),
        "d:/deepcloud/deepcloud/deepcloud-ui/download/rules/DrpyHiker/plugins/chaquopy/libs_py",
    ]:
        if os.path.isdir(cand) and cand not in sys.path:
            sys.path.append(cand)

    mod_name = f"spider_{abs(hash(norm_path))}"
    spec = importlib.util.spec_from_file_location(mod_name, norm_path)
    if not spec or not spec.loader:
        return {"code": "500", "message": "Failed to create spec", "data": None}

    module = importlib.util.module_from_spec(spec)
    sys.modules[mod_name] = module
    spec.loader.exec_module(module)

    import base.spider
    base_cls = getattr(base.spider, "Spider", None)
    spider_cls = getattr(module, "Spider", None)
    if not spider_cls or spider_cls is base_cls:
        for attr_name in dir(module):
            attr = getattr(module, attr_name, None)
            if isinstance(attr, type) and attr is not base_cls:
                if attr_name in ("Spider", "spider", "PySpider", "Main") or (base_cls and issubclass(attr, base_cls)):
                    spider_cls = attr
                    break

    if not spider_cls:
        return {"code": "500", "message": "No Spider class found", "data": None}

    instance = spider_cls()
    if hasattr(instance, "init"):
        try:
            instance.init(extend)
        except Exception:
            pass

    if method == "getDependence":
        res = instance.getDependence() if hasattr(instance, "getDependence") else []
        return {"code": "200", "message": "success", "data": res}

    if not hasattr(instance, method):
        return {"code": "500", "message": f"Method {method} not found", "data": None}

    fn = getattr(instance, method)
    result = fn(*args) if callable(fn) else fn
    if isinstance(result, str):
        s = result.strip()
        if (s.startswith("{") and s.endswith("}")) or (s.startswith("[") and s.endswith("]")):
            try:
                result = json.loads(s)
            except Exception:
                pass

    return {"code": "200", "message": "success", "data": result}

if __name__ == "__main__":
    arg = ""
    try:
        raw_input = ""
        if len(sys.argv) > 1:
            arg = sys.argv[1]
            if os.path.isfile(arg):
                with open(arg, "r", encoding="utf-8") as f:
                    raw_input = f.read()
            else:
                raw_input = arg
        else:
            raw_input = sys.stdin.read()
        payload = json.loads(raw_input) if raw_input else {}
        resp = _load_and_run(payload)
        json_out = json.dumps(resp, ensure_ascii=True)
        print(json_out)
        if arg and os.path.isfile(arg):
            try:
                with open(arg + ".res.json", "w", encoding="utf-8") as rf:
                    rf.write(json_out)
            except Exception:
                pass
    except Exception as e:
        err_resp = {"code": "500", "message": str(e), "data": None}
        json_out = json.dumps(err_resp, ensure_ascii=True)
        print(json_out)
        if arg and os.path.isfile(arg):
            try:
                with open(arg + ".res.json", "w", encoding="utf-8") as rf:
                    rf.write(json_out)
            except Exception:
                pass
''';
}
