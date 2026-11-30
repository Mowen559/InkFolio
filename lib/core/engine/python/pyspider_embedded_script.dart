import 'pyspider_base_spider_source.dart';

/// 内置 Python TVBox / Drpy 运行时环境脚手架脚本
///
/// 遵循白盒中立测试器原则，仅内置通用 `base.spider.Spider` 基类与 RPC 调度入口，
/// 绝不包含任何特定站点的爬虫解析规则或开发机硬编码路径。
class PySpiderEmbeddedScript {
  PySpiderEmbeddedScript._();

  /// 注入标准 `base.spider` 模块与通用 TVBox BaseSpider 基类
  static const String baseSpiderSource = PySpiderBaseSpiderSource.source;

  /// RPC 调度启动器，负责动态挂载 Spider 并执行 invoke / probe / batch / stat / inspect
  static const String entrySource = r'''# -*- coding: utf-8 -*-
import ast, importlib.util, inspect, json, os, platform, sys, time, traceback, types, urllib.parse
from concurrent.futures import ThreadPoolExecutor

for _stream in (sys.stdout, sys.stderr):
    if hasattr(_stream, "reconfigure"):
        try:
            _stream.reconfigure(encoding="utf-8", errors="replace")
        except Exception:
            pass

def _inject_fallback_base_modules():
    try:
        import base.htmlParser  # noqa: F401
    except ImportError:
        hp = types.ModuleType("base.htmlParser")
        class _FallbackJsoup:
            def __init__(self, host=""):
                self.host = host
            def test(self, t, s):
                return True
            def parseHikerToJq(self, p, first=False):
                return ""
        hp.jsoup = _FallbackJsoup
        sys.modules["base.htmlParser"] = hp
    try:
        import base.hiker  # noqa: F401
    except ImportError:
        hk = types.ModuleType("base.hiker")
        hk.MY_TITLE = ""
        hk.MY_TICKET = ""
        hk.CALLBACK_KEY = ""
        hk.my_rule = "{}"
        hk.log = lambda *a: sys.stderr.write(" ".join(str(x) for x in a) + "\n")
        sys.modules["base.hiker"] = hk

def _ensure_base(extra_lib_paths=None):
    try:
        cur_dir = os.path.dirname(os.path.abspath(__file__))
    except Exception:
        cur_dir = os.path.dirname(os.path.abspath(sys.argv[0])) if sys.argv and sys.argv[0] else os.path.abspath(os.getcwd())
    if cur_dir and cur_dir not in sys.path:
        sys.path.insert(0, cur_dir)
    try:
        import base  # noqa: F401
        import base.spider  # noqa: F401
    except ImportError:
        base = None
    for lib_dir in (extra_lib_paths or []):
        if isinstance(lib_dir, str) and os.path.isdir(lib_dir):
            if lib_dir not in sys.path:
                sys.path.append(lib_dir)
            sub_base = os.path.join(lib_dir, "base")
            if base is not None and os.path.isdir(sub_base) and hasattr(base, "__path__"):
                if sub_base not in base.__path__:
                    base.__path__.append(sub_base)
    if not os.environ.get("SSL_CERT_FILE"):
        try:
            import certifi
            _ca = certifi.where()
            if _ca and os.path.isfile(_ca):
                os.environ["SSL_CERT_FILE"] = _ca
                os.environ.setdefault("REQUESTS_CA_BUNDLE", _ca)
        except Exception:
            pass
    _inject_fallback_base_modules()

def _strip_file(p_str):
    if p_str.startswith("file://"):
        p_str = p_str[7:]
        if len(p_str) >= 3 and p_str[0] == "/" and p_str[2] == ":":
            p_str = p_str[1:]
    return p_str

def _resolve_norm_path(py_path):
    norm_path = os.path.normpath(_strip_file(py_path or ""))
    if not os.path.exists(norm_path) and py_path:
        unquoted = os.path.normpath(_strip_file(urllib.parse.unquote(py_path)))
        if os.path.exists(unquoted):
            norm_path = unquoted
    return norm_path

def _add_local_lib_paths(norm_path, extra_lib_paths=None):
    script_dir = os.path.dirname(norm_path)
    if script_dir and script_dir not in sys.path:
        sys.path.insert(0, script_dir)
    parent_dir = os.path.dirname(script_dir)
    if parent_dir and parent_dir not in sys.path:
        sys.path.append(parent_dir)
    cands = [
        os.path.join(script_dir, "libs_py"),
        os.path.join(parent_dir, "libs_py"),
        os.path.join(parent_dir, "chaquopy", "libs_py"),
    ] + list(extra_lib_paths or [])
    for cand in cands:
        if isinstance(cand, str) and os.path.isdir(cand) and cand not in sys.path:
            sys.path.append(cand)

def _load_spider_instance(py_path, extend="", extra_lib_paths=None):
    _ensure_base(extra_lib_paths)
    norm_path = _resolve_norm_path(py_path)
    if not norm_path or not os.path.exists(norm_path):
        raise FileNotFoundError(f"File not found: {norm_path}")
    _add_local_lib_paths(norm_path, extra_lib_paths)
    mod_name = f"spider_{abs(hash(norm_path))}"
    spec = importlib.util.spec_from_file_location(mod_name, norm_path)
    if not spec or not spec.loader:
        raise RuntimeError("Failed to create module spec")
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
        raise RuntimeError("No Spider class found")
    instance = spider_cls()
    if hasattr(instance, "init"):
        try:
            _invoke_adapted(instance.init, [extend])
        except Exception:
            pass
    return instance

def _invoke_adapted(fn, args):
    if not callable(fn):
        return fn
    arg_list = list(args or [])
    try:
        sig = inspect.signature(fn)
        params = list(sig.parameters.values())
        if any(p.kind == inspect.Parameter.VAR_POSITIONAL for p in params):
            return fn(*arg_list)
        pos_params = [p for p in params if p.kind in (inspect.Parameter.POSITIONAL_ONLY, inspect.Parameter.POSITIONAL_OR_KEYWORD)]
        req_count = sum(1 for p in pos_params if p.default is inspect._empty)
        if len(arg_list) < req_count:
            raise TypeError(f"Missing required arguments ({len(arg_list)} < {req_count})")
        return fn(*arg_list[:len(pos_params)])
    except (ValueError, TypeError):
        return fn(*arg_list)

def _decode_str_json(result):
    if isinstance(result, str):
        s = result.strip()
        if (s.startswith("{") and s.endswith("}")) or (s.startswith("[") and s.endswith("]")):
            try:
                return json.loads(s)
            except Exception:
                return result
    return result

def _call_candidates(instance, methods, arg_cands):
    names = [str(m) for m in (methods or []) if m] or ["homeContent"]
    cands = list(arg_cands or [[]])
    last_err = None
    found_any = False
    for name in names:
        if not hasattr(instance, name):
            continue
        found_any = True
        fn = getattr(instance, name)
        for cand in cands:
            try:
                return _decode_str_json(_invoke_adapted(fn, cand if isinstance(cand, list) else [cand]))
            except TypeError as e:
                last_err = e
                continue
    if not found_any:
        if names[0] == "getDependence":
            return []
        raise AttributeError(f"Method {names[0]} not found")
    raise last_err if last_err else AttributeError(f"Method {names[0]} not found")

def _load_and_run(payload):
    py_path = payload.get("pyPath") or ""
    method = payload.get("method") or "homeContent"
    methods = payload.get("methods") or [method]
    args = payload.get("args") or []
    arg_cands = payload.get("argCandidates") or [args]
    extend = payload.get("extend") or ""
    extra_lib_paths = payload.get("extraLibPaths") or []
    try:
        instance = _load_spider_instance(py_path, extend=extend, extra_lib_paths=extra_lib_paths)
        result = _call_candidates(instance, methods, arg_cands)
        return {"code": "200", "message": "success", "data": result}
    except FileNotFoundError as e:
        return {"code": "404", "message": str(e), "data": None}
    except Exception as e:
        lines = traceback.format_exc().strip().splitlines()
        msg = lines[-1] if lines else str(e)
        return {"code": "500", "message": msg, "data": None}

def _items_of(r):
    r = _decode_str_json(r)
    if isinstance(r, list):
        return r
    return r["list"] if isinstance(r, dict) and isinstance(r.get("list"), list) else []

def _classes_of(r):
    r = _decode_str_json(r)
    if not isinstance(r, dict):
        return []
    cs = r.get("class") or r.get("classes") or []
    return cs if isinstance(cs, list) else []

def _probe_one(py_path, extend="", extra_lib_paths=None):
    t0 = time.time()
    res = {"ok": False, "note": "", "ms": 0}
    try:
        obj = _load_spider_instance(py_path, extend=extend, extra_lib_paths=extra_lib_paths)
        hv = _call_candidates(obj, ["homeContent", "getHomeContent"], [[True], [False], []])
        cls = _classes_of(hv)
        rec = _items_of(hv)
        if not rec and hasattr(obj, "homeVideoContent"):
            try:
                rec = _items_of(_call_candidates(obj, ["homeVideoContent", "getHomeVideoContent"], [[], ["1"]]))
            except Exception:
                rec = []
        if cls:
            first = cls[0] if isinstance(cls[0], dict) else {}
            tid = str(first.get("type_id", first.get("id", "")))
            cl = []
            try:
                cl = _items_of(_call_candidates(obj, ["categoryContent"], [[tid, "1", True, {}], [tid, "1", True], [tid, "1"]]))
            except Exception:
                cl = []
            if cl:
                res.update(ok=True, note=f"{len(cls)} 个分类，首类 {len(cl)} 条")
            elif rec:
                res.update(ok=True, note=f"{len(cls)} 个分类，推荐 {len(rec)} 条")
            else:
                res["note"] = "分类数据为空"
        elif rec:
            res.update(ok=True, note=f"仅推荐 {len(rec)} 条")
        else:
            sl = _items_of(_call_candidates(obj, ["searchContentPage", "searchContent"], [["a", False, "1"], ["a", False], ["a"]]))
            res.update(ok=bool(sl), note="仅搜索可用" if sl else "主页/搜索都没有数据")
    except Exception as e:
        res["note"] = str(e)[:160]
    res["ms"] = int((time.time() - t0) * 1000)
    return res

def _handle_batch(payload):
    tasks = payload.get("tasks") or []
    extra_lib_paths = payload.get("extraLibPaths") or []
    try:
        per_tmo = max(1.0, min(15.0, float(payload.get("perTimeout") or 8)))
    except Exception:
        per_tmo = 8.0
    try:
        workers = max(1, min(8, int(payload.get("workers") or 4)))
    except Exception:
        workers = 4

    def run_task(t):
        t0 = time.time()
        mode = t.get("mode") or "call"
        path = t.get("path") or t.get("pyPath") or ""
        ext = t.get("ext") or t.get("extend") or ""
        if mode == "probe":
            return {"res": _probe_one(path, extend=ext, extra_lib_paths=extra_lib_paths)}
        resp = _load_and_run({
            "pyPath": path,
            "extend": ext,
            "methods": t.get("names") or [t.get("method") or "homeContent"],
            "argCandidates": t.get("cands") or [t.get("args") or []],
            "extraLibPaths": extra_lib_paths,
        })
        if resp.get("code") in ("200", 200):
            data = resp.get("data")
            raw = json.dumps({"__str": data} if isinstance(data, str) else data, ensure_ascii=False)
        else:
            raw = json.dumps({"__err": resp.get("message") or "执行失败"}, ensure_ascii=False)
        return {"raw": raw, "ms": int((time.time() - t0) * 1000)}

    results = [None] * len(tasks)
    if tasks:
        with ThreadPoolExecutor(max_workers=workers) as pool:
            futs = [pool.submit(run_task, t) for t in tasks]
            for i, fut in enumerate(futs):
                try:
                    results[i] = fut.result(timeout=per_tmo)
                except Exception as e:
                    mode = tasks[i].get("mode") or "call"
                    results[i] = {"res": {"ok": False, "note": f"超时或异常: {e}", "ms": int(per_tmo * 1000)}} if mode == "probe" else {"raw": json.dumps({"__err": str(e)}, ensure_ascii=False), "ms": int(per_tmo * 1000)}
    return {"code": "200", "message": "success", "data": results}

def _handle_stat(payload):
    _ensure_base(payload.get("extraLibPaths") or [])
    mods = {}
    for m in ("requests", "bs4", "lxml", "pyquery", "Crypto", "Cryptodome", "urllib3"):
        try:
            mods[m] = importlib.util.find_spec(m) is not None
        except Exception:
            mods[m] = False
    return {
        "code": "200",
        "message": "success",
        "data": {
            "ver": f"{platform.python_version()} (DeepCloud Virtual Chaquopy)",
            "mods": mods,
            "inst": [k for k, ok in mods.items() if ok],
            "path": sys.path[:8],
        },
    }

def _handle_inspect(payload):
    _ensure_base(payload.get("extraLibPaths") or [])
    norm_path = _resolve_norm_path(payload.get("pyPath") or "")
    out = {"syntax": None, "missing": [], "warn": []}
    if not norm_path or not os.path.exists(norm_path):
        out["warn"].append(f"文件不存在: {norm_path}")
        return {"code": "200", "message": "success", "data": out}
    try:
        src = open(norm_path, "r", encoding="utf-8", errors="replace").read()
        tree = ast.parse(src, filename=norm_path)
        _add_local_lib_paths(norm_path, payload.get("extraLibPaths") or [])
        seen = set()
        for node in ast.walk(tree):
            roots = [a.name.split(".")[0] for a in node.names] if isinstance(node, ast.Import) else ([node.module.split(".")[0]] if isinstance(node, ast.ImportFrom) and node.module and node.level == 0 else [])
            for root in roots:
                if root in seen or root in sys.builtin_module_names:
                    continue
                seen.add(root)
                try:
                    if importlib.util.find_spec(root) is None:
                        out["missing"].append(root)
                except Exception:
                    out["missing"].append(root)
    except SyntaxError as e:
        out["syntax"] = f"line {e.lineno}: {e.msg}"
    except Exception as e:
        out["warn"].append(str(e))
    return {"code": "200", "message": "success", "data": out}

def _dispatch(payload):
    action = payload.get("action") or "invoke"
    if action == "stat":
        return _handle_stat(payload)
    if action == "inspect":
        return _handle_inspect(payload)
    if action == "probe":
        return {"code": "200", "message": "success", "data": _probe_one(payload.get("pyPath") or "", extend=payload.get("extend") or "", extra_lib_paths=payload.get("extraLibPaths") or [])}
    if action == "batch":
        return _handle_batch(payload)
    return _load_and_run(payload)

if __name__ == "__main__":
    _proto_stdout = sys.stdout
    sys.stdout = sys.stderr
    arg = ""
    try:
        if len(sys.argv) > 1:
            arg = sys.argv[1]
            raw_input = open(arg, "r", encoding="utf-8").read() if os.path.isfile(arg) else arg
        else:
            raw_input = sys.stdin.read()
        payload = json.loads(raw_input) if raw_input else {}
        resp = _dispatch(payload)
        json_out = json.dumps(resp, ensure_ascii=True)
        _proto_stdout.write(json_out + "\n")
        _proto_stdout.flush()
        if arg and os.path.isfile(arg):
            try:
                with open(arg + ".res.json", "w", encoding="utf-8") as rf:
                    rf.write(json_out)
            except Exception:
                pass
    except BaseException as e:
        err_resp = {"code": "500", "message": str(e), "data": None}
        json_out = json.dumps(err_resp, ensure_ascii=True)
        _proto_stdout.write(json_out + "\n")
        _proto_stdout.flush()
        if arg and os.path.isfile(arg):
            try:
                with open(arg + ".res.json", "w", encoding="utf-8") as rf:
                    rf.write(json_out)
            except Exception:
                pass
    finally:
        sys.stdout = _proto_stdout
''';
}
