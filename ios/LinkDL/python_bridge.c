//
//  python_bridge.c
//  LinkDL
//
//  内嵌 CPython 3.14（Python-Apple-support 的 Python.xcframework）的最小桥接。
//  初始化逻辑参考 beeware/Python-Apple-support 的 testbed 与 briefcase-iOS-Xcode-template：
//    1. Python 运行时安装在 App 包的 python/ 目录（标准库 + lib-dynload）
//    2. 业务代码（ld_ios.py、yt_dlp、certifi）在 App 包的 app/ 目录
//    3. 使用 isolated config，手动设置 home 与 module_search_paths
//  初始化完成后释放 GIL，之后 Swift 端可以从任意线程通过 ld_python_call 进入 Python。
//

#include "python_bridge.h"

#include <Python.h>

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#define LD_PATH_MAX 2048

static int g_started = 0;
static char *g_last_error = NULL;

static void ld_set_error(const char *fmt, ...) {
    char buf[8192];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    free(g_last_error);
    g_last_error = strdup(buf);
}

const char *ld_python_last_error(void) {
    return g_last_error ? g_last_error : "";
}

void ld_python_free(char *value) {
    free(value);
}

/// 把当前 Python 异常（traceback）抓成字符串，存到 g_last_error。调用时必须持有 GIL。
static void ld_capture_python_error(void) {
    PyObject *type = NULL, *value = NULL, *tb = NULL;
    PyErr_Fetch(&type, &value, &tb);
    if (type == NULL) {
        ld_set_error("未知的 Python 错误");
        return;
    }
    PyErr_NormalizeException(&type, &value, &tb);

    char *text = NULL;
    PyObject *tb_mod = PyImport_ImportModule("traceback");
    if (tb_mod != NULL) {
        PyObject *fmt = PyObject_GetAttrString(tb_mod, "format_exception");
        if (fmt != NULL) {
            PyObject *lines = PyObject_CallFunctionObjArgs(
                fmt, type, value ? value : Py_None, tb ? tb : Py_None, NULL);
            if (lines != NULL) {
                PyObject *sep = PyUnicode_FromString("");
                if (sep != NULL) {
                    PyObject *joined = PyUnicode_Join(sep, lines);
                    if (joined != NULL) {
                        const char *utf8 = PyUnicode_AsUTF8(joined);
                        if (utf8 != NULL) {
                            text = strdup(utf8);
                        }
                        Py_DECREF(joined);
                    }
                    Py_DECREF(sep);
                }
                Py_DECREF(lines);
            }
            Py_DECREF(fmt);
        }
        Py_DECREF(tb_mod);
    }
    if (PyErr_Occurred()) {
        PyErr_Clear();
    }

    if (text != NULL) {
        free(g_last_error);
        g_last_error = text;
    } else {
        PyObject *s = value ? PyObject_Str(value) : NULL;
        const char *utf8 = s ? PyUnicode_AsUTF8(s) : NULL;
        ld_set_error("%s", utf8 ? utf8 : "Python 错误");
        Py_XDECREF(s);
    }
    Py_XDECREF(type);
    Py_XDECREF(value);
    Py_XDECREF(tb);
}

static int ld_append_path(PyConfig *config, const char *path) {
    wchar_t *wpath = Py_DecodeLocale(path, NULL);
    if (wpath == NULL) {
        ld_set_error("无法解码路径：%s", path);
        return -1;
    }
    PyStatus status = PyWideStringList_Append(&config->module_search_paths, wpath);
    PyMem_RawFree(wpath);
    if (PyStatus_Exception(status)) {
        ld_set_error("设置 Python 模块路径失败：%s", status.err_msg ? status.err_msg : "unknown");
        return -1;
    }
    return 0;
}

int ld_python_start(const char *resource_path) {
    if (g_started) {
        return 0;
    }
    if (resource_path == NULL || resource_path[0] == '\0') {
        ld_set_error("App 资源目录为空");
        return -1;
    }

    char home[LD_PATH_MAX], lib[LD_PATH_MAX], dynload[LD_PATH_MAX];
    char app[LD_PATH_MAX], cacert[LD_PATH_MAX];
    snprintf(home, sizeof(home), "%s/python", resource_path);
    snprintf(lib, sizeof(lib), "%s/python/lib/python%d.%d", resource_path, PY_MAJOR_VERSION, PY_MINOR_VERSION);
    snprintf(dynload, sizeof(dynload), "%s/lib-dynload", lib);
    snprintf(app, sizeof(app), "%s/app", resource_path);
    snprintf(cacert, sizeof(cacert), "%s/app/certifi/cacert.pem", resource_path);

    struct stat st;
    if (stat(home, &st) != 0 || !S_ISDIR(st.st_mode)) {
        ld_set_error("缺少 Python 运行时目录：%s", home);
        return -2;
    }
    if (stat(lib, &st) != 0 || !S_ISDIR(st.st_mode)) {
        ld_set_error("缺少 Python 标准库：%s", lib);
        return -3;
    }
    if (stat(app, &st) != 0 || !S_ISDIR(st.st_mode)) {
        ld_set_error("缺少 Python 应用代码目录：%s", app);
        return -4;
    }

    // Python-Apple-support 的 OpenSSL 没有内置 CA 证书，指向 App 内的 certifi 证书包
    setenv("LANG", "en_US.UTF-8", 1);
    setenv("PYTHONHOME", home, 1);
    setenv("PYTHONDONTWRITEBYTECODE", "1", 1);
    if (stat(cacert, &st) == 0) {
        setenv("SSL_CERT_FILE", cacert, 1);
    }

    PyPreConfig preconfig;
    PyConfig config;
    PyPreConfig_InitIsolatedConfig(&preconfig);
    PyConfig_InitIsolatedConfig(&config);

    preconfig.utf8_mode = 1;
    preconfig.configure_locale = 1;

    config.buffered_stdio = 0;
    config.write_bytecode = 0;
    config.install_signal_handlers = 0;
    config.parse_argv = 0;
#if PY_VERSION_HEX >= 0x030E0000
    config.use_system_logger = 1;
#endif
    config.module_search_paths_set = 1;

    PyStatus status = Py_PreInitialize(&preconfig);
    if (PyStatus_Exception(status)) {
        ld_set_error("Py_PreInitialize 失败：%s", status.err_msg ? status.err_msg : "unknown");
        PyConfig_Clear(&config);
        return -10;
    }

    wchar_t *whome = Py_DecodeLocale(home, NULL);
    if (whome == NULL) {
        ld_set_error("无法解码 PYTHONHOME");
        PyConfig_Clear(&config);
        return -11;
    }
    status = PyConfig_SetString(&config, &config.home, whome);
    PyMem_RawFree(whome);
    if (PyStatus_Exception(status)) {
        ld_set_error("设置 PYTHONHOME 失败：%s", status.err_msg ? status.err_msg : "unknown");
        PyConfig_Clear(&config);
        return -12;
    }

    char *argv[] = {"LinkDL", NULL};
    status = PyConfig_SetBytesArgv(&config, 1, argv);
    if (PyStatus_Exception(status)) {
        ld_set_error("设置 argv 失败：%s", status.err_msg ? status.err_msg : "unknown");
        PyConfig_Clear(&config);
        return -13;
    }

    status = PyConfig_Read(&config);
    if (PyStatus_Exception(status)) {
        ld_set_error("PyConfig_Read 失败：%s", status.err_msg ? status.err_msg : "unknown");
        PyConfig_Clear(&config);
        return -14;
    }

    // 标准库、二进制扩展、业务代码（含 yt_dlp 和 certifi）
    if (ld_append_path(&config, lib) != 0 || ld_append_path(&config, dynload) != 0
        || ld_append_path(&config, app) != 0) {
        PyConfig_Clear(&config);
        return -15;
    }

    status = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(status)) {
        ld_set_error("Python 初始化失败：%s", status.err_msg ? status.err_msg : "unknown");
        return -16;
    }

    g_started = 1;
    // 初始化完成后释放 GIL：之后由 Swift 线程用 PyGILState_Ensure 进入 Python
    PyEval_SaveThread();
    return 0;
}

char *ld_python_call(const char *func_name, const char *arg) {
    if (!g_started) {
        ld_set_error("Python 运行时尚未启动");
        return NULL;
    }
    if (func_name == NULL || func_name[0] == '\0') {
        ld_set_error("函数名为空");
        return NULL;
    }

    PyGILState_STATE gil = PyGILState_Ensure();
    char *result = NULL;

    PyObject *module = PyImport_ImportModule("ld_ios");
    if (module == NULL) {
        ld_capture_python_error();
        goto done;
    }

    PyObject *func = PyObject_GetAttrString(module, func_name);
    if (func == NULL || !PyCallable_Check(func)) {
        ld_set_error("找不到 Python 函数：%s", func_name);
        Py_XDECREF(func);
        Py_DECREF(module);
        if (PyErr_Occurred()) {
            PyErr_Clear();
        }
        goto done;
    }

    const char *arg_str = arg ? arg : "";
    PyObject *py_arg = PyUnicode_DecodeUTF8(arg_str, (Py_ssize_t)strlen(arg_str), "replace");
    PyObject *ret = py_arg ? PyObject_CallFunctionObjArgs(func, py_arg, NULL) : NULL;

    if (ret == NULL) {
        ld_capture_python_error();
    } else if (PyUnicode_Check(ret)) {
        const char *utf8 = PyUnicode_AsUTF8(ret);
        if (utf8 != NULL) {
            result = strdup(utf8);
        } else {
            ld_capture_python_error();
        }
    } else {
        PyObject *as_str = PyObject_Str(ret);
        if (as_str != NULL) {
            const char *utf8 = PyUnicode_AsUTF8(as_str);
            if (utf8 != NULL) {
                result = strdup(utf8);
            }
            Py_DECREF(as_str);
        }
    }

    Py_XDECREF(ret);
    Py_XDECREF(py_arg);
    Py_DECREF(func);
    Py_DECREF(module);

done:
    PyGILState_Release(gil);
    return result;
}
