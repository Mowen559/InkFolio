/// 桌面端持久化 Python Spider 守护进程脚本（对齐 stdin/stdout JSON-Lines 与 _spiders 实例缓存）
///
/// 纯中立白盒宿主脚手架：print 重定向至 stderr 防污染协议通道，每个请求独立线程并发调度。
class PySpiderDaemonSource {
  PySpiderDaemonSource._();

  static const String source = r'''# -*- coding: utf-8 -*-
import base64
import json
import os
import re
import sys
import threading
import traceback
import urllib.parse

for _stream in (sys.stdin, sys.stdout, sys.stderr):
    if hasattr(_stream, "reconfigure"):
        try:
            _stream.reconfigure(encoding="utf-8", errors="replace")
        except Exception:
            pass

_CUR_DIR = os.path.dirname(os.path.abspath(__file__))
if _CUR_DIR not in sys.path:
    sys.path.insert(0, _CUR_DIR)

_PROTO_OUT = sys.stdout.buffer
sys.stdout = sys.stderr

import pyspider_entry as entry  # noqa: E402

_LOCK = threading.Lock()
_WRITE_LOCK = threading.Lock()
_INIT_LOCKS = {}
_SPIDERS = {}
_RECENT_KEY = None
_PROXY_PORT = 19896


def _reply(msg):
    data = (json.dumps(msg, ensure_ascii=True) + "\n").encode("utf-8")
    with _WRITE_LOCK:
        _PROTO_OUT.write(data)
        _PROTO_OUT.flush()


def _refresh_spider_extend(inst, extend):
    if getattr(inst, "_last_extend", None) == extend:
        return
    if hasattr(inst, "setExtendInfo"):
        try:
            entry._invoke_adapted(inst.setExtendInfo, [extend])
        except Exception:
            pass
    if hasattr(inst, "init"):
        try:
            entry._invoke_adapted(inst.init, [extend])
        except Exception:
            pass
    try:
        inst._last_extend = extend
    except Exception:
        pass


def _get_spider(key, py_path, extend="", extra_lib_paths=None):
    global _RECENT_KEY
    norm_path = entry._resolve_norm_path(py_path)
    if not norm_path or not os.path.exists(norm_path):
        raise FileNotFoundError(f"File not found: {norm_path}")
    cache_key = f"{key}|{norm_path}"
    with _LOCK:
        init_lock = _INIT_LOCKS.setdefault(cache_key, threading.Lock())
    with init_lock:
        inst = _SPIDERS.get(cache_key)
        if inst is None:
            inst = entry._load_spider_instance(
                norm_path,
                extend=extend,
                extra_lib_paths=extra_lib_paths or [],
            )
            try:
                inst._site_key = cache_key
                inst._proxy_port = _PROXY_PORT
                inst._last_extend = extend
            except Exception:
                pass
            _SPIDERS[cache_key] = inst
        elif getattr(inst, "_last_extend", None) != extend:
            _refresh_spider_extend(inst, extend)
    with _LOCK:
        _RECENT_KEY = cache_key
    return inst


def _call_op(req):
    py_path = req.get("pyPath") or ""
    key = req.get("key") or "default"
    extend = req.get("extend") or ""
    extra_lib_paths = req.get("extraLibPaths") or []
    method = req.get("method") or "homeContent"
    methods = req.get("methods") or [method]
    args = req.get("args") or []
    arg_cands = req.get("argCandidates") or [args]
    inst = _get_spider(key, py_path, extend=extend, extra_lib_paths=extra_lib_paths)
    return entry._call_candidates(inst, methods, arg_cands)


def _proxy_op(req):
    params = req.get("params") or {}
    if isinstance(params, str):
        params = json.loads(params)
    key = params.get("siteKey") or _RECENT_KEY
    inst = _SPIDERS.get(key)
    if inst is None and key:
        inst = next((v for ck, v in _SPIDERS.items() if ck.startswith(str(key) + "|")), None)
    if inst is None:
        return {"status": 404, "mime": "text/plain", "body": base64.b64encode(b"no spider").decode("ascii"), "headers": "{}"}
    res = inst.localProxy(params)
    if not res:
        return {"status": 404, "mime": "text/plain", "body": "", "headers": "{}"}
    if isinstance(res, dict):
        url = res.get("url") or params.get("url") or ""
        headers = res.get("header") or res.get("headers") or params.get("header") or {}
        if isinstance(headers, str):
            try:
                headers = json.loads(headers)
            except Exception:
                headers = {}
        if not url and "body" in res:
            body = res.get("body") or b""
            if isinstance(body, str):
                body = body.encode("utf-8")
            return {
                "status": int(res.get("status", 200)),
                "mime": str(res.get("mime", "application/octet-stream")),
                "body": base64.b64encode(bytes(body)).decode("ascii"),
                "headers": json.dumps(headers if isinstance(headers, dict) else {}, default=str),
            }
        kind = str(res.get("type") or params.get("type") or "").lower()
        if url and (kind in ("m3u8", "hls", "playlist") or re.search(r"\.m3u8(?:$|\?)", str(url), re.I)):
            q = urllib.parse.urlencode({"url": str(url), "headers": json.dumps(headers, ensure_ascii=False)})
            loc = f"http://127.0.0.1:{_PROXY_PORT}/proxy?{q}"
            return {"status": 302, "mime": "text/plain", "body": "", "headers": json.dumps({"Location": loc})}
        if url:
            q = urllib.parse.urlencode({"url": str(url), "headers": json.dumps(headers, ensure_ascii=False)})
            loc = f"http://127.0.0.1:{_PROXY_PORT}/proxy?{q}"
            return {"status": 302, "mime": "text/plain", "body": "", "headers": json.dumps({"Location": loc})}
    if isinstance(res, (list, tuple)):
        status = int(res[0])
        mime = str(res[1] or "application/octet-stream")
        body = res[2] if len(res) > 2 and res[2] is not None else b""
        if isinstance(body, str):
            body = body.encode("utf-8")
        headers = res[3] if len(res) > 3 else {}
        if not isinstance(headers, str):
            headers = json.dumps(headers or {}, default=str)
        return {
            "status": status,
            "mime": mime,
            "body": base64.b64encode(bytes(body)).decode("ascii"),
            "headers": headers,
        }
    return {"status": 200, "mime": "text/plain", "body": base64.b64encode(str(res).encode("utf-8")).decode("ascii"), "headers": "{}"}


def _handle(req):
    global _PROXY_PORT
    req_id = req.get("id")
    try:
        op = req.get("op") or "call"
        if op == "ping":
            res = sys.version.split()[0]
        elif op == "port":
            _PROXY_PORT = int(req.get("port") or _PROXY_PORT)
            res = _PROXY_PORT
        elif op == "release":
            key = str(req.get("key") or "")
            with _LOCK:
                keys = [k for k in _SPIDERS if k == key or k.startswith(key + "|")]
                spiders = [_SPIDERS.pop(k) for k in keys]
            for sp in spiders:
                try:
                    if hasattr(sp, "destroy"):
                        sp.destroy()
                except Exception:
                    pass
            res = len(spiders)
        elif op == "proxy":
            res = _proxy_op(req)
        elif op == "call":
            res = _call_op(req)
        else:
            raise ValueError(f"unknown op: {op}")
        _reply({"id": req_id, "ok": True, "result": res})
    except FileNotFoundError as err:
        _reply({"id": req_id, "ok": False, "code": 404, "error": str(err)})
    except BaseException as err:
        lines = traceback.format_exc().strip().splitlines()
        msg = lines[-1] if lines else f"{type(err).__name__}: {err}"
        _reply({"id": req_id, "ok": False, "code": 500, "error": msg})


def main():
    for raw in sys.stdin:
        line = raw.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
        except Exception:
            continue
        threading.Thread(target=_handle, args=(req,), daemon=True).start()


if __name__ == "__main__":
    main()
''';
}
