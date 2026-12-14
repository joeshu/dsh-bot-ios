#include "EmbeddedPythonBridge.h"

#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#if defined(DSBOT_PYTHON_NATIVE_ENABLED) && DSBOT_PYTHON_NATIVE_ENABLED == 1
#define PY_SSIZE_T_CLEAN
#include <Python/Python.h>
#endif

static pthread_mutex_t g_py_mutex = PTHREAD_MUTEX_INITIALIZER;
static atomic_int g_py_cancel_requested = 0;

void dsbot_prepare_python_execution(void) {
    atomic_store(&g_py_cancel_requested, 0);
}

int dsbot_python_runtime_available(void) {
#if defined(DSBOT_PYTHON_NATIVE_ENABLED) && DSBOT_PYTHON_NATIVE_ENABLED == 1
    return 1;
#else
    return 0;
#endif
}

void dsbot_free_python_result(DSBotPythonResult result) {
    free(result.output);
    free(result.error);
}

#if defined(DSBOT_PYTHON_NATIVE_ENABLED) && DSBOT_PYTHON_NATIVE_ENABLED == 1

static int g_py_initialized = 0;
static PyThreadState *g_py_main_tstate = NULL;
static atomic_ulong g_active_worker_tid = 0;

static const char *SANDBOX_RUNNER_PY =
    "import ast, gc, importlib, io, os, sys, traceback\n"
    "# Set the default trust for urllib, ssl and the toolkit before the first run.\n"
    "__dsbot_ca_bundle = os.path.join(sys.prefix, 'dsbot-cacert.pem')\n"
    "if not os.environ.get('SSL_CERT_FILE') and os.path.isfile(__dsbot_ca_bundle):\n"
    "    os.environ['SSL_CERT_FILE'] = __dsbot_ca_bundle\n"
    "del __dsbot_ca_bundle\n"
    "__dsbot_sessions = {}\n"
    "__dsbot_session_order = []\n"
    "__DSBOT_MAX_SESSIONS = 3\n"
    "__dsbot_site_mtimes = {}\n"
    "__DSBOT_C_EXT_HINTS = {\n"
    "    'numpy': 'iOS 原生 CPython 不支持动态加载 C 扩展。数值计算可使用内置 math/statistics/array，或改用 node_exec。',\n"
    "    'pandas': '表格分析可使用内置 csv/sqlite3/json，或用 python_pkg 安装纯 Python 的 openpyxl / tabulate。',\n"
    "    'scipy': '可使用内置 math/statistics/decimal/fractions 进行统计与高精度计算。',\n"
    "    'matplotlib': '绘图可直接生成原生 SVG/HTML（工作区自带沙盒渲染预览），无需 matplotlib。',\n"
    "    'PIL': '轻量图像处理/二维码可用 python_pkg 安装纯 Python 包（如 qrcode），或生成 SVG。',\n"
    "    'lxml': 'XML/HTML 解析可使用内置 xml.etree.ElementTree / html.parser，或用 python_pkg 安装 beautifulsoup4。',\n"
    "    'cryptography': '摘要与 HMAC 可使用内置 hashlib/hmac/secrets。',\n"
    "    'cv2': 'iOS 沙盒不支持 OpenCV 原生 C 扩展。',\n"
    "    'torch': 'iOS 沙盒不支持 PyTorch 原生 C 扩展。',\n"
    "    'sklearn': 'iOS 沙盒不支持 scikit-learn 原生 C 扩展，可用纯 Python 算法或内置 statistics 实现。',\n"
    "}\n"
    "def __dsbot_gc(clear_sessions=False):\n"
    "    if clear_sessions:\n"
    "        __dsbot_sessions.clear()\n"
    "        __dsbot_session_order.clear()\n"
    "    gc.collect()\n"
    "def __dsbot_refresh_site_packages(site_packages_dir):\n"
    "    if not site_packages_dir or not os.path.isdir(site_packages_dir):\n"
    "        return\n"
    "    if site_packages_dir not in sys.path:\n"
    "        sys.path.insert(0, site_packages_dir)\n"
    "    try:\n"
    "        st = os.stat(site_packages_dir)\n"
    "        mtime = getattr(st, 'st_mtime_ns', st.st_mtime)\n"
    "    except OSError:\n"
    "        return\n"
    "    prev = __dsbot_site_mtimes.get(site_packages_dir)\n"
    "    if prev is not None and prev != mtime:\n"
    "        importlib.invalidate_caches()\n"
    "        for mod_name in [k for k, v in list(sys.modules.items()) if v is None]:\n"
    "            sys.modules.pop(mod_name, None)\n"
    "    __dsbot_site_mtimes[site_packages_dir] = mtime\n"
    "class __DSBotBoundedOutput(io.TextIOBase):\n"
    "    def __init__(self, limit, stream_cb=None):\n"
    "        self.limit = limit\n"
    "        self.parts = []\n"
    "        self.size = 0\n"
    "        self.truncated = False\n"
    "        self._stream_cb = stream_cb\n"
    "        self._stream_buf = []\n"
    "        self._stream_buf_len = 0\n"
    "    @property\n"
    "    def encoding(self):\n"
    "        return 'utf-8'\n"
    "    def writable(self):\n"
    "        return True\n"
    "    def _flush_stream(self):\n"
    "        if self._stream_cb is not None and self._stream_buf:\n"
    "            chunk = ''.join(self._stream_buf)\n"
    "            self._stream_buf.clear()\n"
    "            self._stream_buf_len = 0\n"
    "            try:\n"
    "                self._stream_cb(chunk)\n"
    "            except Exception:\n"
    "                pass\n"
    "    def flush(self):\n"
    "        self._flush_stream()\n"
    "    def write(self, text):\n"
    "        if not isinstance(text, str):\n"
    "            raise TypeError('write() argument must be str')\n"
    "        remaining = self.limit - self.size\n"
    "        if remaining > 0 and text:\n"
    "            part = text[:remaining]\n"
    "            self.parts.append(part)\n"
    "            self.size += len(part)\n"
    "            if self._stream_cb is not None:\n"
    "                self._stream_buf.append(part)\n"
    "                self._stream_buf_len += len(part)\n"
    "                if '\\n' in part or self._stream_buf_len >= 512:\n"
    "                    self._flush_stream()\n"
    "        if len(text) > remaining:\n"
    "            self.truncated = True\n"
    "        return len(text)\n"
    "    def getvalue(self):\n"
    "        self._flush_stream()\n"
    "        text = ''.join(self.parts)\n"
    "        if self.truncated:\n"
    "            marker = '\\n[输出已截断至 32,000 字符]'\n"
    "            text = text[:self.limit - len(marker)] + marker\n"
    "        return text\n"
    "def __dsbot_text(text, limit):\n"
    "    # Swift consumes NUL-terminated UTF-8. Preserve the rest of binary-like logs.\n"
    "    text = text.replace('\\x00', '\\\\x00')\n"
    "    if not text.isascii():\n"
    "        text = text.encode('utf-8', 'backslashreplace').decode('utf-8')\n"
    "    if len(text) > limit:\n"
    "        marker = '\\n[转义输出已截断]\\n'\n"
    "        tail = min(limit // 4, 4096)\n"
    "        text = text[:limit - tail - len(marker)] + marker + text[-tail:]\n"
    "    return text\n"
    "def __dsbot_run(code_str, workspace_dir='', site_packages_dir='', session_id='', stateful=False, reset_state=False, max_chars=32000, stream_cb=None):\n"
    "    # Keep REPL variables, but do not leave the host process in the script's cwd.\n"
    "    try:\n"
    "        old_cwd = os.getcwd()\n"
    "    except OSError:\n"
    "        old_cwd = None\n"
    "    old_env = {k: os.environ.get(k) for k in ('WORKSPACE', 'DSH_WORKSPACE')}\n"
    "    added_path = workspace_dir and workspace_dir not in sys.path\n"
    "    try:\n"
    "        out, err = __dsbot_eval(code_str, workspace_dir, site_packages_dir, session_id, stateful, reset_state, max_chars, stream_cb)\n"
    "        return (__dsbot_text(out, max_chars), __dsbot_text(err, max_chars))\n"
    "    finally:\n"
    "        if old_cwd is not None:\n"
    "            try:\n"
    "                os.chdir(old_cwd)\n"
    "            except OSError:\n"
    "                pass  # The host may have removed the original directory.\n"
    "        for key, value in old_env.items():\n"
    "            if value is None:\n"
    "                os.environ.pop(key, None)\n"
    "            else:\n"
    "                os.environ[key] = value\n"
    "        if added_path and workspace_dir in sys.path:\n"
    "            sys.path.remove(workspace_dir)\n"
    "def __dsbot_eval(code_str, workspace_dir='', site_packages_dir='', session_id='', stateful=False, reset_state=False, max_chars=32000, stream_cb=None):\n"
    "    __dsbot_refresh_site_packages(site_packages_dir)\n"
    "    if workspace_dir:\n"
    "        try:\n"
    "            os.chdir(workspace_dir)\n"
    "        except OSError as exc:\n"
    "            return ('', 'WorkspaceError: ' + str(exc))\n"
    "        os.environ['WORKSPACE'] = workspace_dir\n"
    "        os.environ['DSH_WORKSPACE'] = workspace_dir\n"
    "        if workspace_dir not in sys.path:\n"
    "            sys.path.append(workspace_dir)\n"
    "        toolkit = sys.modules.get('dsbot_toolkit')\n"
    "        if toolkit is not None:\n"
    "            toolkit.WORKSPACE = workspace_dir\n"
    "    if session_id and reset_state:\n"
    "        __dsbot_sessions.pop(session_id, None)\n"
    "        if session_id in __dsbot_session_order:\n"
    "            __dsbot_session_order.remove(session_id)\n"
    "    if stateful and session_id:\n"
    "        ns = __dsbot_sessions.get(session_id)\n"
    "        if ns is None:\n"
    "            while len(__dsbot_session_order) >= __DSBOT_MAX_SESSIONS:\n"
    "                evicted = __dsbot_session_order.pop(0)\n"
    "                __dsbot_sessions.pop(evicted, None)\n"
    "            ns = {'__name__': '__main__', '__builtins__': __builtins__}\n"
    "            __dsbot_sessions[session_id] = ns\n"
    "            __dsbot_session_order.append(session_id)\n"
    "        else:\n"
    "            if session_id in __dsbot_session_order:\n"
    "                __dsbot_session_order.remove(session_id)\n"
    "            __dsbot_session_order.append(session_id)\n"
    "    else:\n"
    "        ns = {'__name__': '__main__', '__builtins__': __builtins__}\n"
    "    if workspace_dir:\n"
    "        ns['WORKSPACE'] = workspace_dir\n"
    "    buf = __DSBotBoundedOutput(max_chars, stream_cb)\n"
    "    old_out, old_err = sys.stdout, sys.stderr\n"
    "    sys.stdout = buf\n"
    "    sys.stderr = buf\n"
    "    err_text = ''\n"
    "    try:\n"
    "        tree = ast.parse(code_str, filename='<dsbot-python>', mode='exec')\n"
    "        last_expr = None\n"
    "        if tree.body and isinstance(tree.body[-1], ast.Expr):\n"
    "            last_expr = ast.Expression(body=tree.body.pop().value)\n"
    "            ast.fix_missing_locations(last_expr)\n"
    "        if tree.body:\n"
    "            exec(compile(tree, '<dsbot-python>', 'exec'), ns, ns)\n"
    "        if last_expr is not None:\n"
    "            val = eval(compile(last_expr, '<dsbot-python>', 'eval'), ns, ns)\n"
    "            if val is not None:\n"
    "                print(repr(val))\n"
    "    except SystemExit as exc:\n"
    "        if exc.code is not None and exc.code != 0:\n"
    "            err_text = traceback.format_exc()\n"
    "    except KeyboardInterrupt:\n"
    "        err_text = 'Local Python execution was cancelled or timed out.'\n"
    "    except ModuleNotFoundError as exc:\n"
    "        err_text = traceback.format_exc()\n"
    "        missing = (getattr(exc, 'name', None) or '').split('.')[0]\n"
    "        if missing in __DSBOT_C_EXT_HINTS:\n"
    "            err_text += '\\n[提示] ' + __DSBOT_C_EXT_HINTS[missing]\n"
    "        elif missing:\n"
    "            err_text += f\"\\n[提示] 缺少模块 '{missing}'：若为纯 Python 包，可通过 python_pkg 工具安装后直接导入（无需重启 App）。\"\n"
    "    except BaseException:\n"
    "        err_text = traceback.format_exc()\n"
    "    finally:\n"
    "        sys.stdout = old_out\n"
    "        sys.stderr = old_err\n"
    "    out = buf.getvalue()\n"
    "    if len(err_text) > max_chars:\n"
    "        err_text = err_text[:max_chars-4096] + '\\n...\\n' + err_text[-4091:]\n"
    "    return (out, err_text)\n";

static int ensure_python_initialized_locked(const char *python_home, char **err_out) {
    if (g_py_initialized) return 0;
    if (!python_home || python_home[0] == '\0') {
        *err_out = strdup("Python.framework path is missing from app bundle.");
        return -1;
    }

    PyStatus status;
    PyConfig config;
    PyConfig_InitIsolatedConfig(&config);
    config.isolated = 1;
    config.use_environment = 0;
    // CRITICAL on iOS: never overwrite iSH SIGUSR2 or NodeMobile signal handlers.
    config.install_signal_handlers = 0;
    config.write_bytecode = 0;

    status = PyConfig_SetBytesString(&config, &config.home, python_home);
    if (PyStatus_Exception(status)) {
        *err_out = strdup(status.err_msg ? status.err_msg : "PyConfig_SetBytesString(home) failed");
        PyConfig_Clear(&config);
        return -1;
    }

    // Explicitly configure PEP 730 module_search_paths rather than relying on implicit getpath discovery:
    //   1) <python_home>/lib/python3.15
    //   2) <python_home>/lib/python3.15/lib-dynload
    size_t home_len = strlen(python_home);
    const char *stdlib_suffix = "/lib/python3.15";
    const char *dynload_suffix = "/lib/python3.15/lib-dynload";
    char *stdlib_path = (char *)malloc(home_len + strlen(stdlib_suffix) + 1);
    char *dynload_path = (char *)malloc(home_len + strlen(dynload_suffix) + 1);
    if (!stdlib_path || !dynload_path) {
        free(stdlib_path);
        free(dynload_path);
        PyConfig_Clear(&config);
        *err_out = strdup("Out of memory allocating Python module search paths.");
        return -1;
    }
    memcpy(stdlib_path, python_home, home_len);
    strcpy(stdlib_path + home_len, stdlib_suffix);
    memcpy(dynload_path, python_home, home_len);
    strcpy(dynload_path + home_len, dynload_suffix);

    config.module_search_paths_set = 1;
    wchar_t *w_stdlib = Py_DecodeLocale(stdlib_path, NULL);
    wchar_t *w_dynload = Py_DecodeLocale(dynload_path, NULL);
    free(stdlib_path);
    free(dynload_path);
    if (!w_stdlib || !w_dynload) {
        if (w_stdlib) PyMem_RawFree(w_stdlib);
        if (w_dynload) PyMem_RawFree(w_dynload);
        PyConfig_Clear(&config);
        *err_out = strdup("Failed to decode Python PEP 730 stdlib paths.");
        return -1;
    }
    status = PyWideStringList_Append(&config.module_search_paths, w_stdlib);
    if (!PyStatus_Exception(status)) {
        status = PyWideStringList_Append(&config.module_search_paths, w_dynload);
    }
    PyMem_RawFree(w_stdlib);
    PyMem_RawFree(w_dynload);
    if (PyStatus_Exception(status)) {
        *err_out = strdup(status.err_msg ? status.err_msg : "PyWideStringList_Append(module_search_paths) failed");
        PyConfig_Clear(&config);
        return -1;
    }

    status = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(status)) {
        *err_out = strdup(status.err_msg ? status.err_msg : "Py_InitializeFromConfig failed");
        return -1;
    }

    // Install helper runner once into __main__
    if (PyRun_SimpleString(SANDBOX_RUNNER_PY) != 0) {
        *err_out = strdup("Failed to install embedded Python sandbox runner.");
        return -1;
    }

    // Release GIL from the initializing thread so worker threads can acquire cleanly
    g_py_main_tstate = PyEval_SaveThread();
    g_py_initialized = 1;
    return 0;
}

// Python executions are serialized by g_py_mutex. Use a separate lock so
// cancellation never waits on the interpreter or on the GIL.
static pthread_mutex_t watchdog_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t watchdog_changed = PTHREAD_COND_INITIALIZER;

typedef struct {
    struct timespec deadline;
    atomic_int done;
} WatchdogCtx;

static void *timeout_watchdog_thread(void *arg) {
    WatchdogCtx *w = (WatchdogCtx *)arg;
    pthread_mutex_lock(&watchdog_lock);
    while (!atomic_load(&w->done) && !atomic_load(&g_py_cancel_requested)) {
        struct timespec now;
        clock_gettime(CLOCK_MONOTONIC, &now);
        struct timespec remaining = {
            .tv_sec = w->deadline.tv_sec - now.tv_sec,
            .tv_nsec = w->deadline.tv_nsec - now.tv_nsec
        };
        if (remaining.tv_nsec < 0) {
            remaining.tv_sec--;
            remaining.tv_nsec += 1000000000L;
        }
        if (remaining.tv_sec < 0) break;
        if (pthread_cond_timedwait_relative_np(&watchdog_changed, &watchdog_lock, &remaining) != 0) break;
    }
    pthread_mutex_unlock(&watchdog_lock);
    if (!atomic_load(&w->done)) {
        PyGILState_STATE gstate = PyGILState_Ensure();
        unsigned long tid = atomic_load(&g_active_worker_tid);
        if (tid && !atomic_load(&w->done)) {
            if (PyThreadState_SetAsyncExc(tid, PyExc_KeyboardInterrupt) > 1) {
                PyThreadState_SetAsyncExc(tid, NULL);
            }
        }
        PyGILState_Release(gstate);
    }
    return NULL;
}

void dsbot_cancel_python_execution(void) {
    pthread_mutex_lock(&watchdog_lock);
    atomic_store(&g_py_cancel_requested, 1);
    pthread_cond_signal(&watchdog_changed);
    pthread_mutex_unlock(&watchdog_lock);
}

void dsbot_python_gc(int clear_sessions) {
    if (pthread_mutex_trylock(&g_py_mutex) != 0) return;
    if (!g_py_initialized) {
        pthread_mutex_unlock(&g_py_mutex);
        return;
    }
    PyGILState_STATE gstate = PyGILState_Ensure();
    PyObject *main_mod = PyImport_AddModule("__main__");
    PyObject *main_dict = main_mod ? PyModule_GetDict(main_mod) : NULL;
    PyObject *gc_fn = main_dict ? PyDict_GetItemString(main_dict, "__dsbot_gc") : NULL;
    if (gc_fn && PyCallable_Check(gc_fn)) {
        PyObject *arg = clear_sessions ? Py_True : Py_False;
        PyObject *ret = PyObject_CallFunctionObjArgs(gc_fn, arg, NULL);
        if (!ret) {
            PyErr_Clear();
        } else {
            Py_DECREF(ret);
        }
    }
    PyGILState_Release(gstate);
    pthread_mutex_unlock(&g_py_mutex);
}

static DSBotPythonStreamCallback g_active_stream_cb = NULL;
static void *g_active_stream_ctx = NULL;

static PyObject *dsbot_py_stream_emit(PyObject *self, PyObject *arg) {
    (void)self;
    if (g_active_stream_cb && PyUnicode_Check(arg)) {
        Py_ssize_t len = 0;
        const char *utf8 = PyUnicode_AsUTF8AndSize(arg, &len);
        if (utf8 && len > 0) {
            g_active_stream_cb(utf8, (size_t)len, g_active_stream_ctx);
        } else if (!utf8) {
            PyErr_Clear();
        }
    }
    Py_RETURN_NONE;
}

static PyMethodDef g_dsbot_stream_method_def = {
    "__dsbot_stream_emit",
    dsbot_py_stream_emit,
    METH_O,
    "Internal streaming stdout/stderr chunk callback."
};

static DSBotPythonResult execute_python_session(
    const char *code,
    size_t length,
    int timeout_ms,
    const char *python_home,
    const char *workspace_dir,
    const char *site_packages_dir,
    const char *session_id,
    int stateful,
    int reset_state,
    int prepared,
    DSBotPythonStreamCallback stream_cb,
    void *stream_ctx
) {
    DSBotPythonResult result = {0};
    if (!code || length == 0 || length > 65536 || timeout_ms <= 0) {
        result.error = strdup("Python source must be non-empty and within 64 KiB.");
        result.exit_code = 2;
        return result;
    }

    pthread_mutex_lock(&g_py_mutex);
    if (!prepared) atomic_store(&g_py_cancel_requested, 0);
    if (atomic_load(&g_py_cancel_requested)) {
        pthread_mutex_unlock(&g_py_mutex);
        result.error = strdup("Local Python execution was cancelled before starting.");
        result.exit_code = 1;
        return result;
    }

    char *init_err = NULL;
    if (ensure_python_initialized_locked(python_home, &init_err) != 0) {
        pthread_mutex_unlock(&g_py_mutex);
        result.error = init_err ? init_err : strdup("Failed to initialize embedded Python.");
        result.exit_code = 1;
        return result;
    }

    WatchdogCtx watchdog = { .done = 0 };
    clock_gettime(CLOCK_MONOTONIC, &watchdog.deadline);
    watchdog.deadline.tv_sec += timeout_ms / 1000;
    watchdog.deadline.tv_nsec += (timeout_ms % 1000) * 1000000L;
    if (watchdog.deadline.tv_nsec >= 1000000000L) {
        watchdog.deadline.tv_sec++;
        watchdog.deadline.tv_nsec -= 1000000000L;
    }
    pthread_t watchdog_tid;

    PyGILState_STATE gstate = PyGILState_Ensure();
    PyThreadState *tstate = PyThreadState_Get();
    atomic_store(&g_active_worker_tid, tstate ? tstate->thread_id : 0);

    if (atomic_load(&g_py_cancel_requested) ||
        pthread_create(&watchdog_tid, NULL, timeout_watchdog_thread, &watchdog) != 0) {
        atomic_store(&g_active_worker_tid, 0);
        PyGILState_Release(gstate);
        result.error = strdup(atomic_load(&g_py_cancel_requested)
            ? "Local Python execution was cancelled before starting."
            : "Python timeout monitor unavailable. Script was not started.");
        result.exit_code = 1;
        pthread_mutex_unlock(&g_py_mutex);
        return result;
    }

    g_active_stream_cb = stream_cb;
    g_active_stream_ctx = stream_ctx;

    PyObject *main_mod = PyImport_AddModule("__main__");
    PyObject *main_dict = main_mod ? PyModule_GetDict(main_mod) : NULL;
    PyObject *runner = main_dict ? PyDict_GetItemString(main_dict, "__dsbot_run") : NULL;
    if (!runner || !PyCallable_Check(runner)) {
        result.error = strdup("Embedded Python runner function unavailable.");
        result.exit_code = 1;
    } else {
        PyObject *py_code = PyUnicode_FromStringAndSize(code, (Py_ssize_t)length);
        PyObject *py_ws = PyUnicode_FromString(workspace_dir ? workspace_dir : "");
        PyObject *py_sp = PyUnicode_FromString(site_packages_dir ? site_packages_dir : "");
        PyObject *py_sid = PyUnicode_FromString(session_id ? session_id : "");
        PyObject *py_stateful = stateful ? Py_True : Py_False;
        PyObject *py_reset = reset_state ? Py_True : Py_False;
        PyObject *py_max_chars = PyLong_FromLong(32000);
        PyObject *py_stream_fn = stream_cb ? PyCFunction_New(&g_dsbot_stream_method_def, NULL) : Py_NewRef(Py_None);
        if (!py_code || !py_ws || !py_sp || !py_sid || !py_max_chars || !py_stream_fn) {
            Py_XDECREF(py_code);
            Py_XDECREF(py_ws);
            Py_XDECREF(py_sp);
            Py_XDECREF(py_sid);
            Py_XDECREF(py_max_chars);
            Py_XDECREF(py_stream_fn);
            PyErr_Clear();
            result.error = strdup("Invalid UTF-8 in Python execution arguments.");
            result.exit_code = 2;
        } else {
            PyObject *ret = PyObject_CallFunctionObjArgs(
                runner, py_code, py_ws, py_sp, py_sid, py_stateful, py_reset, py_max_chars, py_stream_fn, NULL
            );
            Py_DECREF(py_code);
            Py_DECREF(py_ws);
            Py_DECREF(py_sp);
            Py_DECREF(py_sid);
            Py_DECREF(py_max_chars);
            Py_DECREF(py_stream_fn);
            if (!ret) {
                PyErr_Clear();
                result.error = strdup("Embedded Python execution aborted unexpectedly.");
                result.exit_code = 1;
            } else if (PyTuple_Check(ret) && PyTuple_Size(ret) == 2) {
                const char *out_s = PyUnicode_AsUTF8(PyTuple_GetItem(ret, 0));
                const char *err_s = PyUnicode_AsUTF8(PyTuple_GetItem(ret, 1));
                if (!out_s || !err_s) {
                    PyErr_Clear();
                    result.error = strdup("Unable to encode Python execution result as UTF-8.");
                    result.exit_code = 2;
                } else {
                    if (out_s[0] != '\0') result.output = strdup(out_s);
                    if (err_s[0] != '\0') {
                        result.error = strdup(err_s);
                        result.exit_code = 1;
                    }
                }
                Py_DECREF(ret);
            } else {
                Py_DECREF(ret);
                result.error = strdup("Unexpected return type from embedded Python runner.");
                result.exit_code = 1;
            }
        }
    }

    g_active_stream_cb = NULL;
    g_active_stream_ctx = NULL;
    atomic_store(&g_active_worker_tid, 0);
    pthread_mutex_lock(&watchdog_lock);
    // A C extension may hold the GIL beyond the deadline, or user code may
    // catch KeyboardInterrupt. The host owns the final outcome in both cases.
    struct timespec finished;
    clock_gettime(CLOCK_MONOTONIC, &finished);
    int cancelled = atomic_load(&g_py_cancel_requested);
    int expired = finished.tv_sec > watchdog.deadline.tv_sec ||
        (finished.tv_sec == watchdog.deadline.tv_sec && finished.tv_nsec >= watchdog.deadline.tv_nsec);
    atomic_store(&watchdog.done, 1);
    pthread_cond_signal(&watchdog_changed);
    pthread_mutex_unlock(&watchdog_lock);
    PyGILState_Release(gstate);
    pthread_join(watchdog_tid, NULL);

    if ((cancelled || expired) && (result.exit_code == 0 ||
        (result.error && (strcmp(result.error, "Local Python execution was cancelled or timed out.") == 0 ||
                          strcmp(result.error, "Embedded Python execution aborted unexpectedly.") == 0)))) {
        free(result.error);
        result.error = strdup(cancelled ? "Local Python execution was cancelled." :
                                         "Local Python execution timed out.");
        result.exit_code = 1;
    }

    pthread_mutex_unlock(&g_py_mutex);
    return result;
}

DSBotPythonResult dsbot_execute_python_session(
    const char *code, size_t length, int timeout_ms, const char *python_home,
    const char *workspace_dir, const char *site_packages_dir, const char *session_id,
    int stateful, int reset_state
) {
    return execute_python_session(code, length, timeout_ms, python_home, workspace_dir,
                                  site_packages_dir, session_id, stateful, reset_state, 0, NULL, NULL);
}

DSBotPythonResult dsbot_execute_prepared_python_session(
    const char *code, size_t length, int timeout_ms, const char *python_home,
    const char *workspace_dir, const char *site_packages_dir, const char *session_id,
    int stateful, int reset_state
) {
    return execute_python_session(code, length, timeout_ms, python_home, workspace_dir,
                                  site_packages_dir, session_id, stateful, reset_state, 1, NULL, NULL);
}

DSBotPythonResult dsbot_execute_prepared_python_session_streaming(
    const char *code, size_t length, int timeout_ms, const char *python_home,
    const char *workspace_dir, const char *site_packages_dir, const char *session_id,
    int stateful, int reset_state, DSBotPythonStreamCallback stream_cb, void *stream_ctx
) {
    return execute_python_session(code, length, timeout_ms, python_home, workspace_dir,
                                  site_packages_dir, session_id, stateful, reset_state, 1, stream_cb, stream_ctx);
}

DSBotPythonResult dsbot_execute_python(
    const char *code,
    size_t length,
    int timeout_ms,
    const char *python_home,
    const char *workspace_dir
) {
    return dsbot_execute_python_session(
        code, length, timeout_ms, python_home, workspace_dir, "", "", 0, 0
    );
}

#else

void dsbot_cancel_python_execution(void) {
    atomic_store(&g_py_cancel_requested, 1);
}

void dsbot_python_gc(int clear_sessions) {
    (void)clear_sessions;
}

DSBotPythonResult dsbot_execute_python_session(
    const char *code,
    size_t length,
    int timeout_ms,
    const char *python_home,
    const char *workspace_dir,
    const char *site_packages_dir,
    const char *session_id,
    int stateful,
    int reset_state
) {
    (void)code; (void)length; (void)timeout_ms; (void)python_home;
    (void)workspace_dir; (void)site_packages_dir; (void)session_id;
    (void)stateful; (void)reset_state;
    DSBotPythonResult result = {0};
    result.error = strdup(
        "Native Python.xcframework is not linked in this build (DSBOT_PYTHON_NATIVE_ENABLED=0). "
        "Run scripts/prepare-python-xcframework.py and build with DSBOT_PYTHON_NATIVE_ENABLED=1."
    );
    result.exit_code = 127;
    return result;
}

DSBotPythonResult dsbot_execute_prepared_python_session(
    const char *code, size_t length, int timeout_ms, const char *python_home,
    const char *workspace_dir, const char *site_packages_dir, const char *session_id,
    int stateful, int reset_state
) {
    return dsbot_execute_python_session(code, length, timeout_ms, python_home, workspace_dir,
                                        site_packages_dir, session_id, stateful, reset_state);
}

DSBotPythonResult dsbot_execute_prepared_python_session_streaming(
    const char *code, size_t length, int timeout_ms, const char *python_home,
    const char *workspace_dir, const char *site_packages_dir, const char *session_id,
    int stateful, int reset_state, DSBotPythonStreamCallback stream_cb, void *stream_ctx
) {
    (void)stream_cb; (void)stream_ctx;
    return dsbot_execute_python_session(code, length, timeout_ms, python_home, workspace_dir,
                                        site_packages_dir, session_id, stateful, reset_state);
}

DSBotPythonResult dsbot_execute_python(
    const char *code,
    size_t length,
    int timeout_ms,
    const char *python_home,
    const char *workspace_dir
) {
    return dsbot_execute_python_session(
        code, length, timeout_ms, python_home, workspace_dir, "", "", 0, 0
    );
}

#endif
