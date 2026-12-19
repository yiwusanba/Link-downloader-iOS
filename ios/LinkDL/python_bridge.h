#ifndef LD_PYTHON_BRIDGE_H
#define LD_PYTHON_BRIDGE_H

#ifdef __cplusplus
extern "C" {
#endif

/// 启动内嵌的 Python 运行时（幂等）。成功返回 0，失败返回负数。
/// resource_path 是 App 的 Bundle.main.resourcePath（里面应有 python/ 和 app/）。
int ld_python_start(const char *resource_path);

/// 调用 Python 模块 ld_ios 中的函数，传入一个 UTF-8 字符串参数。
/// 成功返回 malloc 出来的 UTF-8 JSON 字符串（用 ld_python_free 释放）；失败返回 NULL。
char *ld_python_call(const char *func_name, const char *arg);

/// 释放 ld_python_call 返回的字符串。
void ld_python_free(char *value);

/// 最近一次失败的原因（UTF-8，不会返回 NULL）。调用方不要释放。
const char *ld_python_last_error(void);

#ifdef __cplusplus
}
#endif

#endif /* LD_PYTHON_BRIDGE_H */
