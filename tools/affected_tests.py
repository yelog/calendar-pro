"""预览本次改动涉及的测试。加 --run 执行，或用 --only 指定复核后的 XCTest 范围。"""

import argparse
import json
import re
import shlex
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
UNIT = "CalendarProTests"
UI = "CalendarProUITests"


@dataclass
class Suite:
    path: Path
    methods: set[str]
    symbols: set[str]


def changed_paths():
    paths = set()
    for args in (
        ["diff", "--name-only", "--no-renames", "-z", "HEAD", "--"],
        ["ls-files", "--others", "--exclude-standard", "-z"],
    ):
        output = subprocess.check_output(["git", *args], cwd=ROOT, text=True)
        paths.update(Path(name) for name in output.split("\0") if name)
    return sorted(paths)


def discover_suites():
    suites = {}
    for target in (UNIT, UI):
        for path in sorted((ROOT / target).rglob("*.swift")):
            source = path.read_text(encoding="utf-8")
            classes = re.findall(
                r"^(?:final )?class (\w+)\s*:\s*XCTestCase\s*\{(.*?)^\}",
                source, re.MULTILINE | re.DOTALL,
            )
            for name, body in classes:
                methods = set(re.findall(r"^\s*func (test\w+)\(\)", body, re.MULTILINE))
                if methods:
                    references = source if len(classes) == 1 else body
                    suites[f"{target}/{name}"] = Suite(
                        path.relative_to(ROOT), methods, set(re.findall(r"\b\w+\b", references))
                    )
    return suites


def split_test_methods(source):
    pattern = re.compile(
        r"^(?:    @\w+[^\n]*\n)*    func (test\w+)\(\)[^{\n]*\{(?:[^\n]*\}|.*?^    \})[ \t]*$",
        re.MULTILINE | re.DOTALL,
    )
    methods = {match[1]: match[0] for match in pattern.finditer(source)}
    shared = [line for line in pattern.sub("", source).splitlines() if line.strip()]
    return methods, shared


def tests_in_file(path, suites):
    names = {name for name, suite in suites.items() if suite.path == path}
    fallback = names if path.parts[0] == UNIT else set()
    if len(names) != 1:
        return fallback
    name = next(iter(names))
    try:
        original = subprocess.check_output(
            ["git", "show", f"HEAD:{path}"], cwd=ROOT, text=True, stderr=subprocess.DEVNULL
        )
    except subprocess.CalledProcessError:
        return fallback
    before, old_shared = split_test_methods(original)
    after, new_shared = split_test_methods((ROOT / path).read_text(encoding="utf-8"))
    if old_shared != new_shared or before.keys() - after.keys() or after.keys() != suites[name].methods:
        return fallback
    changed = {f"{name}/{method}" for method in after if before.get(method) != after[method]}
    return changed or fallback


def related_tests(path, suites):
    if path.parts[0] in (UNIT, UI):
        return tests_in_file(path, suites)
    if path.parts[0] != "CalendarPro" or path.suffix != ".swift":
        return set()

    symbols = {path.stem}
    if (ROOT / path).is_file():
        source = (ROOT / path).read_text(encoding="utf-8")
        symbols.update(re.findall(
            r"^(?:final )?(?:struct|enum|class|actor|protocol|typealias) (\w+)",
            source, re.MULTILINE,
        ))
    direct = {f"{UNIT}/{symbol}Tests" for symbol in symbols | {path.stem.removesuffix("View")}}
    return direct.intersection(suites) or {
        name for name, suite in suites.items()
        if name.startswith(f"{UNIT}/") and symbols.intersection(suite.symbols)
    }


def plan(paths, suites):
    selected = set()
    python_tests = set()
    unresolved = []
    for path in paths:
        if path.suffix == ".md" or (path.parts[:2] == ("docs", "plans") and path.suffix == ".png"):
            print(f"{path} → 文档，跳过自动化测试")
            continue
        if path.suffix == ".py" and path.parent in (Path("tools"), Path("tools/tests")):
            test = path
            if path.parent == Path("tools"):
                test = Path("tools/tests") / f"test_{path.stem}.py"
            if test.name.startswith("test_") and (ROOT / test).is_file():
                python_tests.add(str(test))
                print(f"{path} → {test}")
                continue
        matches = related_tests(path, suites)
        if matches:
            selected.update(matches)
            print(f"{path} → {', '.join(sorted(matches))}")
        else:
            unresolved.append(path)
            reason = "需按行为选取 UI 方法" if path.parts[0] == UI else "未匹配，请检查调用方和相关测试"
            print(f"{path} → {reason}")
    return selected, python_tests, unresolved


def selected_methods(selectors, suites):
    methods = set()
    for selector in selectors:
        parts = selector.split("/")
        name = "/".join(parts[:2])
        if name not in suites or len(parts) not in (2, 3):
            raise ValueError(f"无效的测试范围 {selector}，应为 Target/Class[/testMethod]")
        if len(parts) == 3:
            if parts[2] not in suites[name].methods:
                raise ValueError(f"找不到测试方法 {selector}")
            methods.add(selector)
        elif parts[0] == UI:
            raise ValueError("UI 测试需指定具体方法")
        else:
            methods.update(f"{name}/{method}" for method in suites[name].methods)
    return methods


def xcode_command(selectors):
    if not selectors:
        raise ValueError("缺少 -only-testing 范围")
    command = [
        "xcodebuild", "test", "-quiet", "-project", "CalendarPro.xcodeproj",
        "-scheme", "CalendarPro", "-destination", "platform=macOS",
        "-derivedDataPath", ".build/ScopedTests",
        "CODE_SIGNING_ALLOWED=YES", "CODE_SIGN_IDENTITY=-",
        "PRODUCT_BUNDLE_IDENTIFIER=com.yelog.scopedtests.$(PRODUCT_NAME:rfc1034identifier)",
    ]
    if any(name.startswith(f"{UI}/") for name in selectors):
        command.extend(["-parallel-testing-enabled", "NO"])
    return command + [
        f"-only-testing:{name}" for name in sorted(selectors)
        if name.rsplit("/", 1)[0] not in selectors
    ]


def run_xcode(command, expected):
    result = Path(tempfile.mkdtemp(prefix="CalendarPro-")) / "Tests.xcresult"
    print(f"测试记录 {result}", flush=True)
    subprocess.run([*command, "-resultBundlePath", str(result)], cwd=ROOT, check=True)
    summary = json.loads(subprocess.check_output([
        "xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(result),
    ]))
    print(f"通过 {summary['passedTests']} 项，跳过 {summary['skippedTests']} 项")
    if summary["passedTests"] != expected or summary["totalTestCount"] != expected:
        raise ValueError("实际通过的用例数与计划不符，请检查测试记录和 Xcode 工程注册情况")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", nargs="*", type=Path, help="仓库相对路径，默认读取 Git 工作区变更")
    parser.add_argument("--only", action="append", help="仅选择 Target/Class[/testMethod]，可重复")
    parser.add_argument("--run", action="store_true", help="执行预览的范围")
    args = parser.parse_args(argv)
    if args.only and args.paths:
        parser.error("--only 指定最终范围，不能与文件路径混用")
    if any(not path.parts or path.is_absolute() or ".." in path.parts for path in args.paths):
        parser.error("请提供相对于仓库根目录的文件路径")
    suites = discover_suites()
    if args.only:
        selected, python_tests, unresolved = set(args.only), set(), []
    else:
        selected, python_tests, unresolved = plan(args.paths or changed_paths(), suites)

    methods = selected_methods(selected, suites)
    if python_tests:
        python_command = ["python3", "-B", "-m", "unittest", *sorted(python_tests)]
        print(shlex.join(python_command), flush=True)
    if methods:
        command = xcode_command(selected)
        print(f"选中 {len(methods)} 项 XCTest")
        print(shlex.join(command), flush=True)
    if unresolved:
        print("有文件需补充判断。请用 --only 指定最终范围，或单独执行适用的检查。")
        return 2 if args.run else 0
    if not python_tests and not methods:
        print("无需运行测试。")
    if args.run and python_tests:
        subprocess.run(python_command, cwd=ROOT, check=True)
    if args.run and methods:
        run_xcode(command, len(methods))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, OSError) as error:
        sys.exit(str(error))
    except subprocess.CalledProcessError as error:
        sys.exit(error.returncode)
