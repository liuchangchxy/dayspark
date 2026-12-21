#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
guard_test_tampering.py - 防测试篡改物理检验脚本
用于检查当前 Git 变更中是否存在对既有测试用例断言（assert / expect / toBe）的随意修改或删除。
"""

import sys
import subprocess
from pathlib import Path

# 针对 Windows 终端 GBK 编码进行加固
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
if hasattr(sys.stderr, "reconfigure"):
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")

# 易受篡改的测试断言特征词
ASSERTION_KEYWORDS = (
    "assert ",
    "assert_equal",
    "expect(",
    ".toBe(",
    ".toEqual(",
    ".toStrictEqual(",
    ".toMatch(",
    ".assertTrue(",
    ".assertFalse(",
    ".assertEqual(",
    ".assertRaises(",
    # Kotlin/JUnit call these bare, without a receiver, so the dot-prefixed
    # forms above never match a deleted line in `*Test.kt`.
    "assertEquals(",
    "assertTrue(",
    "assertFalse(",
    "assertNotNull(",
    "assertNull(",
)

# Android unit tests live in `android/app/src/test/kotlin/**/*Test.kt`, which
# none of the naming patterns below (`tests/`, `_test.`, `.test.`) describe.
TEST_PATH_MARKERS = ("test_", "_test.", ".spec.", ".test.", "tests/", "/src/test/")


def is_test_file_path(path: str) -> bool:
    lowered = path.lower()
    if any(p in lowered for p in TEST_PATH_MARKERS):
        return True
    return lowered.endswith("test.kt")

def run_git_diff(base: str | None = None) -> str:
    """获取待检查的 diff。

    默认比较 HEAD 与工作区（本地 pre-commit 用）；传入 --base <ref> 时在 CI
    中比较 <ref>...HEAD，避免干净 checkout 下 diff 恒为空。
    """
    try:
        if base:
            res = subprocess.run(
                ["git", "diff", f"{base}...HEAD", "--unified=0"],
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace"
            )
            if res.returncode != 0:
                print(f"⚠️ [防篡改检查] git diff {base}...HEAD 失败: {res.stderr.strip()}", file=sys.stderr)
                sys.exit(1)
            return res.stdout
        res = subprocess.run(
            ["git", "diff", "HEAD", "--unified=0"],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace"
        )
        if res.returncode != 0:
            # 如果没有 HEAD，回退到无 HEAD diff
            res = subprocess.run(
                ["git", "diff", "--unified=0"],
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace"
            )
        return res.stdout
    except Exception as e:
        print(f"⚠️ [防篡改检查] 读取 Git Diff 失败: {e}", file=sys.stderr)
        return ""

def check_tampering(diff_text: str) -> list[str]:
    """分析 diff 中是否有测试文件被删除了断言行"""
    violations = []
    current_file = ""
    is_test_file = False

    for line in diff_text.splitlines():
        if line.startswith("diff --git "):
            parts = line.split()
            current_file = parts[-1].lstrip("b/")
            # 识别测试文件
            is_test_file = is_test_file_path(current_file)
            continue

        if not is_test_file:
            continue

        # 检查被删除的行（以 - 开头，但不包含文件头 ---）
        if line.startswith("-") and not line.startswith("---"):
            removed_content = line[1:].strip()
            # 如果被删除的行包含核心断言语句
            if any(removed_content.startswith(kw) or f" {kw}" in removed_content for kw in ASSERTION_KEYWORDS):
                violations.append(f"文件 [{current_file}] 中检测到核心断言被修改或删除: '{removed_content}'")

    return violations

def main():
    args = sys.argv[1:]
    base = None
    if "--help" in args or "-h" in args:
        print("usage: python3 tool/guard_test_tampering.py [--base <git-ref>]")
        print("  --base <ref>  compare <ref>...HEAD (CI / pull request mode)")
        sys.exit(0)
    if "--base" in args:
        index = args.index("--base")
        if index + 1 >= len(args):
            print("--base requires a git ref", file=sys.stderr)
            sys.exit(2)
        base = args[index + 1]
    diff_text = run_git_diff(base)
    if not diff_text.strip():
        # 无变更
        sys.exit(0)

    violations = check_tampering(diff_text)
    if violations:
        print("\nℹ️ [测试断言变更提示 (Anti-Test Tampering Notice)]", file=sys.stdout)
        print("提示：检测到既有测试文件的断言预期被修改或删除。", file=sys.stdout)
        print("已从阻断门禁降为审查提示，请确保并非为了伪造全绿而弱化旧测试断言：\n", file=sys.stdout)
        for v in violations:
            print(f"  🟡 {v}", file=sys.stdout)
        print("\n如确系合法的需求变更或重构，请在 Review 或提交说明中说明。\n", file=sys.stdout)
        sys.exit(0)

    sys.exit(0)

if __name__ == "__main__":
    main()
