"""命令行入口：argparse + 各子命令。"""

from __future__ import annotations

import argparse
import getpass
import os
import subprocess
import sys
from typing import Any, Callable, Iterable, Optional

from . import __version__
from .api import Child, SchoolAPI
from .batch import describe_batch
from .config import (
    DEFAULT_BASE_URL,
    FOCUS_SUBJECT_IDS,
    SCORE_SUBJECT_IDS,
    SUBJECT_NAMES,
    state_dir,
)
from .errors import (
    CapabilityUnavailable,
    NotFound,
    SessionMissing,
    UsageError,
    XiaoxianError,
)
from .exam import ExamReport, available_batches, collect_exam, local_iso
from .rank import estimate_rows, per_subject_notes
from .roster import compute_places, load_roster, match_entry
from .report import (
    anonymize_name,
    key_value_table,
    numeric_keys,
    render_markdown,
    render_table,
    to_csv_text,
    to_json_text,
    write_text,
)
from .scan import (
    DEFAULT_MAX_NUMBERS,
    expand_numbers,
    numbers_from_files,
    scan,
    scan_rows,
)
from .session import (
    Session,
    clear_session,
    load_session,
    mask_token,
    read_token_argument,
    save_session,
    session_from_tokens,
)
from .transport import Client, UrllibTransport

EXAM_COLUMNS = (
    "科目",
    "得分",
    "满分",
    "得分率",
    "等级",
    "赋分",
    "班排",
    "年级排",
    "班均",
    "年均",
    "与班均差",
    "错题数",
    "名次变化",
)
SCAN_COLUMNS = ("学生", "班级") + EXAM_COLUMNS


# ----------------------------------------------------------------------
# 运行时上下文
# ----------------------------------------------------------------------
class Context:
    def __init__(self, args: argparse.Namespace):
        self.args = args
        self.quiet = bool(getattr(args, "quiet", False))
        self.verbose = bool(getattr(args, "verbose", False))
        self._session: Optional[Session] = None
        self._client: Optional[Client] = None

    def log(self, message: str) -> None:
        if not self.quiet:
            print(message, file=sys.stderr)

    def debug(self, message: str) -> None:
        if self.verbose and not self.quiet:
            print(message, file=sys.stderr)

    # -- 会话 -----------------------------------------------------------
    def load_session(self) -> Session:
        if self._session:
            return self._session
        token = read_token_argument(self.args.token, self.args.token_file)
        if token:
            self._session = session_from_tokens(token, base_url=self.args.base_url)
            return self._session
        env_token = os.environ.get("XX_TOKEN")
        if env_token:
            self._session = session_from_tokens(env_token.strip(), base_url=self.args.base_url)
            return self._session
        stored = load_session()
        if stored:
            self._session = stored
            return stored
        raise SessionMissing("还没有可用的登录态。")

    def client(self) -> Client:
        if self._client:
            return self._client
        self.load_session()
        self._client = Client(
            self.args.base_url,
            token_provider=lambda: self._session.access_token if self._session else None,
            interval=self.args.interval,
            jitter=self.args.jitter,
            timeout=self.args.timeout,
            retries=self.args.retries,
            logger=self.debug,
        )
        return self._client

    def api(self) -> SchoolAPI:
        return SchoolAPI(self.client())


# ----------------------------------------------------------------------
# 参数解析
# ----------------------------------------------------------------------
def _add_global_options(parser: argparse.ArgumentParser, *, suppress_defaults: bool) -> None:
    """全局选项。放在根解析器和每个子命令上各一份，这样 `xx exam --token X`
    和 `xx --token X exam` 都能用；子命令上的那份用 SUPPRESS 默认值，
    避免把根解析器已经读到的值覆盖掉。"""

    def default(value: Any) -> Any:
        return argparse.SUPPRESS if suppress_defaults else value

    parser.add_argument("--base-url", default=default(DEFAULT_BASE_URL), help="上游 API 根地址")
    parser.add_argument("--token", default=default(None), help="直接给 access_token（不落盘）")
    parser.add_argument("--token-file", default=default(None), help="从文件读 access_token（纯文本或 JSON）")
    parser.add_argument(
        "--interval", type=float, default=default(0.8), help="请求最小间隔秒数，默认 0.8"
    )
    parser.add_argument("--jitter", type=float, default=default(0.3), help="随机抖动上限秒数，默认 0.3")
    parser.add_argument("--timeout", type=float, default=default(20.0), help="单次请求超时秒数")
    parser.add_argument("--retries", type=int, default=default(2), help="网络/5xx 重试次数")
    parser.add_argument(
        "-v", "--verbose", action="store_true", default=default(False), help="打印每个请求"
    )
    parser.add_argument(
        "-q", "--quiet", action="store_true", default=default(False), help="不打印进度到 stderr"
    )


def build_parser() -> argparse.ArgumentParser:
    shared = argparse.ArgumentParser(add_help=False)
    _add_global_options(shared, suppress_defaults=True)

    parser = argparse.ArgumentParser(
        prog="xx",
        allow_abbrev=False,
        description="小闲家长端成绩命令行工具（只用自己的账号取自己的数据）。",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=(
            "常用：\n"
            "  xx login --username 手机号        # 手动过验证码登录，会话存本地\n"
            "  xx whoami                         # 看绑定了哪些孩子\n"
            "  xx exam --exam 期中               # 最近一次期中，9 科一屏\n"
            "  xx exam --format csv --out 期中.csv\n"
            "  xx scan --school-code <数字编号> --numbers 20260901-20260944\n"
        ),
    )
    parser.add_argument("--version", action="version", version=f"xx {__version__}")
    _add_global_options(parser, suppress_defaults=False)

    subparsers = parser.add_subparsers(dest="command", required=True)
    _ = shared  # 每个子命令复用同一份全局选项定义

    # login
    login = subparsers.add_parser("login", parents=[shared], help="用账号密码登录（人工过图形验证码）")
    login.add_argument("--username", help="学校账号（手机号/学号）")
    login.add_argument("--password", help="不传则交互式输入（不落盘）")
    login.add_argument("--no-save", action="store_true", help="只打印会话信息，不写本地状态")

    # whoami
    who = subparsers.add_parser("whoami", parents=[shared], help="看当前账号绑定的孩子")
    who.add_argument("--json", action="store_true")

    # children 别名
    subparsers.add_parser("children", parents=[shared], help="whoami 的别名")

    # logout
    subparsers.add_parser("logout", parents=[shared], help="删除本地会话文件")

    # subjects
    subjects = subparsers.add_parser("subjects", parents=[shared], help="列科目字典")
    subjects.add_argument("--json", action="store_true")

    # schools / classes
    schools = subparsers.add_parser("schools", parents=[shared], help="按名字搜学校（拿学校 UUID）")
    schools.add_argument("name", help="学校全名或前缀")
    schools.add_argument("--json", action="store_true")

    classes = subparsers.add_parser("classes", parents=[shared], help="列某校各年级的班级（公开字典）")
    classes.add_argument("--school", help="学校 UUID；不给就用当前孩子学校的名字查")
    classes.add_argument("--json", action="store_true")

    # latest
    latest = subparsers.add_parser("latest", parents=[shared], help="最新一次发布的卷（最便宜的探针）")
    latest.add_argument("--child", help="孩子 uid 或姓名")
    latest.add_argument("--json", action="store_true")

    # batches
    batches = subparsers.add_parser("batches", parents=[shared], help="列出可识别的考试批次（不取详情）")
    batches.add_argument("--child", help="孩子 uid 或姓名")
    batches.add_argument("--year", type=int)
    batches.add_argument("--json", action="store_true")

    # exam
    exam = subparsers.add_parser("exam", parents=[shared], help="取最近一次某类考试的全科成绩")
    exam.add_argument("--child", help="孩子 uid 或姓名")
    exam.add_argument("--exam", dest="exam_type", default="期中", help="考试类型关键词，默认 期中")
    exam.add_argument("--year", type=int, help="学年（如 2026），默认最近学年")
    exam.add_argument("--term", help="限定学年学期，如 2026-1")
    exam.add_argument("--subjects", default="5科", help="5科(默认,语数英物化) / 9科 / all / 1,2,3 / 1-9")
    exam.add_argument(
        "--distribution",
        action=argparse.BooleanOptionalAction,
        default=True,
        help="取分数段分布（默认开；它决定班级人数 / 名次变化能否算出来）",
    )
    exam.add_argument("--format", dest="fmt", default="table", choices=("table", "md", "json", "csv"))
    exam.add_argument("--out", help="写到文件（csv 自动加 BOM）")
    exam.add_argument("--columns", help="只输出这些列，逗号分隔")
    exam.add_argument("--no-summary", action="store_true", help="不打印孩子/批次/汇总抬头")
    exam.add_argument("--anonymize", action="store_true", help="孩子姓名打码")

    # rank
    rank = subparsers.add_parser(
        "rank",
        parents=[shared],
        allow_abbrev=False,
        help="单科班排/年级排 + 两种口径总分位次（原始分 / 赋分）",
        description=(
            "按语数英物化 5 科给出：单科原始分位次（学校发布）、单科赋分位次"
            "（由整班等级序列反推）、两种口径的总分与位次估算。"
        ),
    )
    rank.add_argument("--child", help="孩子 uid 或姓名")
    rank.add_argument("--exam", dest="exam_type", default="期中")
    rank.add_argument("--year", type=int)
    rank.add_argument("--term")
    rank.add_argument("--subjects", default="5科", help="默认语数英物化 5 科")
    rank.add_argument("--format", dest="fmt", default="table", choices=("table", "md", "json", "csv"))
    rank.add_argument("--section", default="subjects", choices=("subjects", "totals", "estimates"),
                      help="csv/md 时导出哪一段，默认 subjects")
    rank.add_argument("--out", help="写到文件")
    rank.add_argument("--roster", help="学校/老师发的成绩单 CSV，合并后算精确总分排名")
    rank.add_argument("--student-number", help="成绩单里对应本孩子的学号（默认用账号里的）")
    rank.add_argument("--student-name", help="成绩单里对应本孩子的姓名（按学号匹配不到时用）")
    rank.add_argument("--anonymize", action="store_true")
    rank.add_argument("--no-summary", action="store_true")

    # scan
    scanner = subparsers.add_parser(
        "scan",
        parents=[shared],
        allow_abbrev=False,
        help="按学号批量取数（需要学校数字编号；见 README 能力边界）",
        description="按学号扫描同校学生的成绩。需要 --school-code（二维码里的数字学校编号）。",
    )
    scanner.add_argument("numbers", nargs="*", help="学号，支持 20260901-20260944 区间")
    scanner.add_argument(
        "--numbers",
        dest="numbers_option",
        action="append",
        default=[],
        help="学号（可多次给，支持区间/逗号分隔）",
    )
    scanner.add_argument("--numbers-file", action="append", default=[], help="从文件读学号（每行一个，# 注释）")
    scanner.add_argument("--school-code", help="学校下发的数字学校编号（二维码第一段）")
    scanner.add_argument("--exam", dest="exam_type", default="期中")
    scanner.add_argument("--year", type=int)
    scanner.add_argument("--distribution", action="store_true")
    scanner.add_argument("--max-numbers", type=int, default=DEFAULT_MAX_NUMBERS)
    scanner.add_argument("--no-cache", action="store_true", help="不复用本地学号解析缓存")
    scanner.add_argument("--format", dest="fmt", default="table", choices=("table", "md", "json", "csv"))
    scanner.add_argument("--out", help="写到文件")
    scanner.add_argument("--dry-run", action="store_true", help="只展开学号、不发请求")
    scanner.add_argument("--no-summary", action="store_true", help="不打印解析统计与状态表")
    scanner.add_argument("--anonymize", action="store_true", help="只输出 学生1/学生2…，不带姓名")

    # doctor
    doctor = subparsers.add_parser("doctor", parents=[shared], help="自检：登录态、接口连通性、能力边界")
    doctor.add_argument("--school-code", help="顺带探测数字学校编号是否可用")
    doctor.add_argument("--number", help="配合 --school-code 探测某个学号")

    return parser


# ----------------------------------------------------------------------
# 子命令实现
# ----------------------------------------------------------------------
def cmd_login(ctx: Context, args: argparse.Namespace) -> int:
    username = args.username or input("学校账号（手机号/学号）：").strip()
    if not username:
        raise UsageError("账号不能为空。")
    password = args.password
    if password is None:
        password = getpass.getpass("密码（不会落盘）：")
    if not password:
        raise UsageError("密码不能为空。")

    # 登录必须能在「本地还没有会话」时工作，所以这里不能走 ctx.client()（它会要求已有 token）。
    client = Client(
        args.base_url,
        interval=args.interval,
        jitter=args.jitter,
        timeout=args.timeout,
        retries=args.retries,
        logger=ctx.debug,
    )
    api = SchoolAPI(client)
    captcha_token, image = api.captcha()
    path = state_dir() / "captcha.png"
    path.write_bytes(image)
    print(f"验证码图片：{path}")
    if sys.platform == "darwin":
        try:
            subprocess.run(["open", str(path)], check=False)
        except OSError:
            pass
    code = input("输入验证码：").strip()
    if not code:
        raise UsageError("验证码不能为空。")
    session = api.login(username, password, captcha_token, code)
    session.base_url = args.base_url
    if args.no_save:
        print(f"登录成功，access_token={mask_token(session.access_token)}（未保存）")
        return 0
    saved = save_session(session)
    print(f"登录成功，会话已保存到 {saved}（权限 600）")
    return 0


def cmd_whoami(ctx: Context, args: argparse.Namespace) -> int:
    api = ctx.api()
    data = api.children()
    if getattr(args, "json", False):
        print(
            to_json_text(
                {
                    "parent_name": data.parent_name,
                    "parent_mobile": masked_mobile(data.parent_mobile),
                    "children": [
                        {
                            "uid": child.uid,
                            "name": child.name,
                            "school": child.school_name,
                            "grade": child.grade_name,
                            "class": child.class_name,
                            "student_number": child.student_number,
                        }
                        for child in data.children
                    ],
                }
            )
        )
        return 0

    print(f"家长：{data.parent_name}（{masked_mobile(data.parent_mobile)}）")
    if not data.children:
        print("没有绑定任何孩子。")
        return 0
    rows = [
        {
            "姓名": child.name,
            "学校": child.school_name,
            "年级": child.grade_name,
            "班级": child.class_name,
            "学号": child.student_number,
            "uid": child.uid,
        }
        for child in data.children
    ]
    print(render_table(list(rows[0].keys()), rows, numeric_columns={"学号"}))
    return 0


def masked_mobile(value: str) -> str:
    if not value or len(value) < 7:
        return value or ""
    return f"{value[:3]}****{value[-4:]}"


def cmd_logout(ctx: Context, args: argparse.Namespace) -> int:
    removed = clear_session()
    print("已删除本地会话。" if removed else "本地没有会话文件。")
    return 0


def cmd_subjects(ctx: Context, args: argparse.Namespace) -> int:
    subjects = [{"id": key, "name": name} for key, name in SUBJECT_NAMES.items()]
    if getattr(args, "json", False):
        print(to_json_text(subjects))
        return 0
    print(render_table(["id", "name"], subjects, numeric_columns={"id"}))
    return 0


def _resolve_school_uuid(api: SchoolAPI, school_arg: Optional[str]) -> tuple[str, str]:
    if school_arg:
        return school_arg, school_arg
    data = api.children()
    if not data.children:
        raise UsageError("当前账号没有孩子，无法推断学校；用 --school 指定。")
    name = data.children[0].school_name
    found = api.search_schools(name)
    if not found:
        raise NotFound(f"学校列表里没有找到：{name}")
    return str(found[0].get("id") or ""), str(found[0].get("name") or name)


def cmd_schools(ctx: Context, args: argparse.Namespace) -> int:
    api = ctx.api()
    found = api.search_schools(args.name)
    if getattr(args, "json", False):
        print(to_json_text(found))
        return 0
    if not found:
        print("没有匹配的学校。上游是按完整名字匹配的，换个写法再试。")
        return 0
    print(render_table(["id", "name", "type"], found, numeric_columns={"type"}))
    return 0


def cmd_classes(ctx: Context, args: argparse.Namespace) -> int:
    api = ctx.api()
    school_id, school_name = _resolve_school_uuid(api, args.school)
    groups = api.classes(school_id)
    if getattr(args, "json", False):
        print(to_json_text(groups))
        return 0
    print(f"学校：{school_name}（{school_id}）")
    rows: list[dict[str, Any]] = []
    for group in groups:
        grade = group.get("grade") or {}
        grade_name = grade.get("name") or "未知年级"
        for subject in group.get("general") or []:
            names = [
                str(item.get("name"))
                for item in (subject.get("classes") or [])
                if isinstance(item, dict)
            ]
            rows.append(
                {
                    "年级": grade_name,
                    "分科": subject.get("subject_name") or "",
                    "班级数": len(names),
                    "班级": "、".join(names),
                }
            )
    numeric = {key for key in rows[0].keys() if key != "班级"} if rows else set()
    print(render_table(list(rows[0].keys()) if rows else ["年级"], rows, numeric_columns=numeric))
    return 0


def _select_child(api: SchoolAPI, selector: Optional[str]) -> Child:
    data = api.children()
    children = data.children
    if not children:
        raise UsageError("当前账号没有绑定孩子。")
    if selector:
        for child in children:
            if child.uid == selector or child.uid.startswith(selector):
                return child
            if selector and selector in (child.name or ""):
                return child
        raise UsageError(f"没有匹配的孩子：{selector}")
    if len(children) > 1:
        names = "、".join(child.name or child.uid for child in children)
        raise UsageError(f"账号下有 {len(children)} 个孩子（{names}），用 --child 指定。")
    return children[0]


def cmd_latest(ctx: Context, args: argparse.Namespace) -> int:
    api = ctx.api()
    child = _select_child(api, args.child)
    payload = api.latest(child.uid) or {}
    if getattr(args, "json", False):
        print(to_json_text(payload))
        return 0
    items = [
        ("孩子", child.name),
        ("试卷", payload.get("paper_name")),
        ("科目", SUBJECT_NAMES.get(api_int(payload.get("subject_id")), payload.get("subject_id"))),
        ("分数", payload.get("student_score")),
        ("更新时间", payload.get("update_time")),
        ("错题", payload.get("wrong_text")),
    ]
    print(key_value_table(items))
    return 0


def api_int(value: Any) -> Optional[int]:
    try:
        return int(value)
    except (TypeError, ValueError):
        return None


def cmd_batches(ctx: Context, args: argparse.Namespace) -> int:
    api = ctx.api()
    child = _select_child(api, args.child)
    year, batches = available_batches(api, child, year=args.year, log=ctx.log)
    if getattr(args, "json", False):
        print(
            to_json_text(
                {
                    "child": child.name,
                    "year": year,
                    "batches": [
                        {
                            "exam_type": batch.exam_type,
                            "term": batch.term,
                            "subjects": sorted(batch.subjects),
                            "papers": len(batch.papers),
                            "earliest": batch.earliest.isoformat() if batch.earliest else None,
                            "latest": batch.latest.isoformat() if batch.latest else None,
                            "label": describe_batch(batch),
                        }
                        for batch in batches
                    ],
                }
            )
        )
        return 0
    print(f"{child.name} · {year} 学年，可识别 {len(batches)} 个批次：")
    rows = [
        {
            "批次": batch.label(),
            "科目数": len(batch.subjects),
            "卷数": len(batch.papers),
            "最早": batch.earliest.strftime("%Y-%m-%d") if batch.earliest else "",
            "最新": batch.latest.strftime("%Y-%m-%d") if batch.latest else "",
        }
        for batch in batches
    ]
    if rows:
        print(render_table(list(rows[0].keys()), rows, numeric_columns=numeric_keys(rows)))
    return 0


def parse_subjects(spec: str) -> list[int]:
    text = (spec or "").strip().lower()
    if text in ("5科", "5", "focus", "语数英物化", ""):
        return list(FOCUS_SUBJECT_IDS)
    if text in ("9科", "9", "score", "default"):
        return list(SCORE_SUBJECT_IDS)
    if text in ("all", "全部"):
        return sorted(SUBJECT_NAMES)
    if text in ("core", "主三科"):
        return [1, 2, 3]
    if text in ("elective", "等级科"):
        return [4, 5, 6, 7, 8, 9]
    result: list[int] = []
    for chunk in text.split(","):
        chunk = chunk.strip()
        if not chunk:
            continue
        if "-" in chunk:
            left, _, right = chunk.partition("-")
            if left.strip().isdigit() and right.strip().isdigit():
                result.extend(range(int(left), int(right) + 1))
                continue
        if chunk.isdigit():
            result.append(int(chunk))
            continue
        raise UsageError(f"看不懂 --subjects 的这一段：{chunk!r}")
    if not result:
        raise UsageError("--subjects 没有解析出任何科目。")
    return sorted(set(result))


def _report_payload(report: ExamReport, anonymize: bool) -> dict[str, Any]:
    label = anonymize_name(report.child.name, 1) if anonymize else report.child.name
    return {
        "student": {
            "name": label,
            "uid": report.child.uid,
            "school": report.child.school_name,
            "grade": report.child.grade_name,
            "class": report.child.class_name,
            "student_number": report.child.student_number,
        },
        "year": report.year,
        "batch": {
            "exam_type": report.exam_type,
            "term": report.term,
            "label": report.batch.label(),
            "earliest": local_iso(report.batch.earliest),
            "latest": local_iso(report.batch.latest),
        },
        "summary": report.summary(),
        "subjects": report.rows(),
    }


def _emit_rows(ctx: Context, rows: list[dict[str, Any]], *, columns: Iterable[str], fmt: str, out: Optional[str]) -> None:
    if not rows:
        ctx.log("没有可输出的行。")
        return
    columns = list(columns)
    if fmt == "csv":
        write_text(to_csv_text(rows, columns), out, bom=True)
        return
    if fmt == "json":
        write_text(to_json_text(rows), out)
        return
    if fmt == "md":
        write_text(render_markdown(columns, rows), out)
        return
    print(render_table(columns, rows, numeric_columns=numeric_keys(rows)))


def cmd_exam(ctx: Context, args: argparse.Namespace) -> int:
    api = ctx.api()
    child = _select_child(api, args.child)
    report = collect_exam(
        api,
        child,
        exam_type=args.exam_type,
        year=args.year,
        term=args.term,
        subject_ids=parse_subjects(args.subjects),
        with_distribution=args.distribution,
        log=ctx.log,
    )
    if args.fmt == "json":
        write_text(to_json_text(_report_payload(report, args.anonymize)), args.out)
        return 0

    rows = report.rows()
    if args.columns:
        columns = [column.strip() for column in args.columns.split(",") if column.strip()]
    elif args.fmt == "table":
        columns = list(EXAM_COLUMNS)
    else:
        columns = list(rows[0].keys()) if rows else list(EXAM_COLUMNS)
    if args.anonymize:
        for row in rows:
            row.pop("试卷", None)

    if not args.no_summary:
        name = anonymize_name(child.name, 1) if args.anonymize else child.name
        print(f"{name} · {child.grade_name}{child.class_name}班 · {report.batch.label()}")
        print(key_value_table(list(report.summary().items())))
        print()

    if args.fmt == "table":
        print(render_table(columns, rows, numeric_columns=numeric_keys(rows)))
        if args.out:
            write_text(render_table(columns, rows, numeric_columns=numeric_keys(rows)), args.out)
        return 0
    _emit_rows(ctx, rows, columns=columns, fmt=args.fmt, out=args.out)
    return 0


def _check_roster_consistency(
    report: ExamReport,
    matched: Any,
    subjects: list[int],
    log: Callable[[str], None],
) -> None:
    """成绩单里她的单科分应与接口一致；不一致提示（可能不是同一场考试）。"""
    mismatches: list[str] = []
    for row in report.scores:
        if row.subject_id not in subjects or row.score is None:
            continue
        sheet = matched.raw.get(row.subject_id)
        if sheet is None:
            continue
        if abs(float(sheet) - float(row.score)) > 0.05:
            mismatches.append(f"{row.subject_name} 表格 {sheet:g} vs 接口 {row.score:g}")
    if mismatches:
        log("警告：成绩单与接口的单科分不一致，可能不是同一场考试：" + "；".join(mismatches))


RANK_SUBJECT_COLUMNS = (
    "科目",
    "原始分",
    "原始分满分",
    "赋分",
    "赋分满分",
    "原始分班排",
    "原始分年级排",
    "赋分班排",
    "赋分年级排",
    "班级人数",
    "年级人数",
    "班排百分位",
    "年级排百分位",
)


def cmd_rank(ctx: Context, args: argparse.Namespace) -> int:
    api = ctx.api()
    child = _select_child(api, args.child)
    report = collect_exam(
        api,
        child,
        exam_type=args.exam_type,
        year=args.year,
        term=args.term,
        subject_ids=parse_subjects(args.subjects),
        with_distribution=True,
        log=ctx.log,
    )
    subject_rows = report.rank_rows()
    totals = [total.as_row() for total in report.totals()]
    estimate_rows_ = estimate_rows(report)
    notes = per_subject_notes(report)

    places: list[dict[str, Any]] = []
    if args.roster:
        subjects = parse_subjects(args.subjects)
        entries = load_roster(args.roster, subjects=subjects)
        matched = match_entry(
            entries,
            number=args.student_number or child.student_number,
            name=args.student_name or child.name,
        )
        if matched is None:
            raise UsageError(
                "成绩单里没有找到这个孩子；用 --student-number 或 --student-name 指定表格里的写法。"
            )
        _check_roster_consistency(report, matched, subjects, ctx.log)
        places = [
            {
                "范围": place.scope,
                "口径": place.label,
                "总分": place.total,
                "满分": place.full,
                "名次": place.rank,
                "并列人数": place.ties,
                "参与人数": place.size,
                "备注": place.note,
            }
            for place in compute_places(
                entries,
                number=args.student_number or child.student_number,
                name=args.student_name or child.name,
                klass=child.class_name,
                subjects=subjects,
            )
        ]
        notes.append("成绩单合并后的总分排名来自你提供的表格，不是上游接口数据")

    if args.fmt == "json":
        payload = _report_payload(report, args.anonymize)
        payload["rank"] = {
            "subjects": subject_rows,
            "totals": totals,
            "estimates": estimate_rows_,
            "roster_places": places,
            "notes": notes,
        }
        write_text(to_json_text(payload), args.out)
        return 0

    if args.fmt in ("csv", "md"):
        sections = {
            "subjects": subject_rows,
            "totals": totals,
            "estimates": estimate_rows_,
        }
        rows = sections[args.section]
        columns = list(rows[0].keys()) if rows else []
        if not columns:
            ctx.log("没有可导出的行。")
            return 0
        if args.fmt == "csv":
            write_text(to_csv_text(rows, columns), args.out, bom=True)
        else:
            write_text(render_markdown(columns, rows), args.out)
        return 0

    if not args.no_summary:
        name = anonymize_name(child.name, 1) if args.anonymize else child.name
        print(f"{name} · {child.grade_name}{child.class_name}班 · {report.batch.label()}")
        print()
    print("【单科排名】原始分位次由学校发布；物化赋分位次由整班/整年级等级序列反推（同级并列）")
    print(render_table(RANK_SUBJECT_COLUMNS, subject_rows, numeric_columns=numeric_keys(subject_rows)))
    print()
    print("【总分】两种口径")
    print(render_table(["口径", "合计", "满分", "构成"], totals, numeric_columns=numeric_keys(totals)))
    print()
    print("【总分位次估算】学校没有发布总分与总排名，以下为反推估计，不是官方名次")
    print(
        render_table(
            ["口径", "位次对象", "位次均值法", "独立合成(偏乐观)", "估算区间", "人数"],
            estimate_rows_,
            numeric_columns=numeric_keys(estimate_rows_),
        )
    )
    if places:
        print()
        print("【成绩单合并排名】按你提供的成绩单重算，范围以表格覆盖的人数为准")
        print(
            render_table(
                ["范围", "口径", "总分", "满分", "名次", "并列人数", "参与人数", "备注"],
                places,
                numeric_columns=numeric_keys(places),
            )
        )
    print()
    for note in notes:
        print(f"- {note}")
    return 0


def cmd_scan(ctx: Context, args: argparse.Namespace) -> int:
    spec_lists = list(args.numbers_option or []) + list(args.numbers or [])
    file_chunks = numbers_from_files(args.numbers_file) if args.numbers_file else []
    if not spec_lists and not file_chunks:
        raise UsageError("至少给一个学号或 --numbers-file。")
    if file_chunks:
        spec_lists.append(",".join(file_chunks))
    numbers = expand_numbers(spec_lists, limit=args.max_numbers)

    if args.dry_run:
        print(f"将处理 {len(numbers)} 个学号：{numbers[0]} … {numbers[-1]}")
        print(f"数字学校编号：{args.school_code or '（未提供，真实运行时会被拒绝）'}")
        print(
            f"每位学生预计请求数：1（学年）+ {len(SCORE_SUBJECT_IDS)}（卷列表）+ "
            f"{len(SCORE_SUBJECT_IDS)}（卷详情）= {1 + 2 * len(SCORE_SUBJECT_IDS)}"
        )
        return 0

    if not args.school_code:
        raise CapabilityUnavailable(
            "scan 需要 --school-code（学校下发的数字学校编号）。",
            hint=(
                "上游 /students/info 把 school_id 当二维码里的数字编号解析："
                "UUID 会被 400001 拒绝。没有数字编号时，学号无法解析成学生，"
                "这是上游的能力边界，不是脚本的问题。"
            ),
        )

    api = ctx.api()
    result = scan(
        api,
        numbers,
        school_code=args.school_code,
        exam_type=args.exam_type,
        year=args.year,
        with_distribution=args.distribution,
        use_cache=not args.no_cache,
        log=ctx.log,
    )

    counts = result.counts()
    if not args.no_summary:
        print(
            f"解析：成功 {counts.get('resolved', 0)} · 不存在 {counts.get('not_found', 0)} · "
            f"无权限 {counts.get('denied', 0)} · 其他失败 {counts.get('error', 0)}"
        )
        target_rows = [
            {
                "学号": target.number,
                "状态": TARGET_STATUS_LABELS.get(target.status, target.status),
                "姓名": target.name,
                "班级": target.class_name,
                "说明": target.detail,
            }
            for target in result.targets
        ]
        if target_rows:
            print(render_table(list(target_rows[0].keys()), target_rows))
            print()

    rows = scan_rows(result)
    if args.anonymize:
        labels: dict[str, str] = {}
        for row in rows:
            label = str(row["学生"])
            labels.setdefault(label, f"学生{len(labels) + 1}")
            row["学生"] = labels[label]

    if not rows:
        raise CapabilityUnavailable(
            "没有取到任何成绩。",
            hint=(
                "如果解析全部失败，多半是 --school-code 不对；如果解析成功但全部 denied，"
                "说明上游拒绝读取未绑定到当前账号的学生（400007）。"
            ),
        )

    columns = list(SCAN_COLUMNS)
    _emit_rows(ctx, rows, columns=columns, fmt=args.fmt, out=args.out)
    return 0


TARGET_STATUS_LABELS = {
    "resolved": "已解析",
    "not_found": "不存在",
    "denied": "无权限",
    "error": "失败",
}


def cmd_doctor(ctx: Context, args: argparse.Namespace) -> int:
    checks: list[tuple[str, str]] = []

    def record(name: str, status: str) -> None:
        checks.append((name, status))
        ctx.log(f"{status:4} {name}")

    try:
        session = ctx.load_session()
        record("本地登录态", f"ok（{mask_token(session.access_token)}）")
    except SessionMissing as exc:
        record("本地登录态", f"缺失：{exc.message}")
        print(key_value_table(checks))
        return 3

    api = ctx.api()
    try:
        data = api.children()
        record("孩子列表 /students/list/parent", f"ok（{len(data.children)} 个孩子）")
    except XiaoxianError as exc:
        record("孩子列表", f"失败：{exc.message}")
        print(key_value_table(checks))
        return exc.exit_code

    try:
        services = api.school_services()
        record("学校服务开关", f"ok（{len(services)} 项）")
    except XiaoxianError as exc:
        record("学校服务开关", f"失败：{exc.message}")

    if data.children:
        child = data.children[0]
        try:
            years = api.school_years(child.uid)
            current = SchoolAPI.current_school_year(years)
            record("学年列表", f"ok（{len(years)} 个学年，最近 {current}）")
        except XiaoxianError as exc:
            record("学年列表", f"失败：{exc.message}")
        try:
            papers = api.subject_papers(child.uid, 1, SchoolAPI.current_school_year(years) or 2026)
            record("历史卷列表", f"ok（语文 {len(papers)} 张）")
        except XiaoxianError as exc:
            record("历史卷列表", f"失败：{exc.message}")

    try:
        found = api.search_schools(data.children[0].school_name if data.children else "")
        record("学校搜索", f"ok（{len(found)} 条）")
    except XiaoxianError as exc:
        record("学校搜索", f"失败：{exc.message}")

    if args.school_code:
        probe_number = args.number or (data.children[0].student_number if data.children else "")
        try:
            payload = api.student_info_by_number(args.school_code, probe_number)
            if payload:
                record(
                    "学号解析 /students/info",
                    f"ok（{probe_number} 解析到学生对象，字段：{', '.join(sorted(payload)[:6])}）",
                )
            else:
                record("学号解析 /students/info", f"失败：上游没有 {probe_number} 这个学生")
        except XiaoxianError as exc:
            record("学号解析 /students/info", f"失败：{exc.message}")

    print(key_value_table(checks))
    return 0


# ----------------------------------------------------------------------
# main
# ----------------------------------------------------------------------
COMMANDS = {
    "login": cmd_login,
    "whoami": cmd_whoami,
    "children": cmd_whoami,
    "logout": cmd_logout,
    "subjects": cmd_subjects,
    "schools": cmd_schools,
    "classes": cmd_classes,
    "latest": cmd_latest,
    "batches": cmd_batches,
    "exam": cmd_exam,
    "rank": cmd_rank,
    "scan": cmd_scan,
    "doctor": cmd_doctor,
}


def main(argv: Optional[list[str]] = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    ctx = Context(args)
    handler = COMMANDS[args.command]
    try:
        return handler(ctx, args)
    except KeyboardInterrupt:
        print("\n已中断。", file=sys.stderr)
        return 130
    except XiaoxianError as exc:
        print(f"错误：{exc}", file=sys.stderr)
        return exc.exit_code
    except BrokenPipeError:  # `xx exam | head`
        return 0


if __name__ == "__main__":  # pragma: no cover
    sys.exit(main())