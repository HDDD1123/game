#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""试玩版 2.1：24 条随机事件数据的纯静态校验器。

只读取：
  apps/desktop/data/narrative/events_24.json
  apps/desktop/data/narrative/facts_schema.json

不启动 Godot、不读取存档、不执行事件抽取或结算。标准库实现。
核心检查之一是“文字承诺 = 真实效果”：从 preview/feedback 抽出带符号或
带资源名的数字，要求在该 choice 的 costs/effects 中找到同键同量级的整数项。

用法（仓库根目录）：
  <python> apps/desktop/tests/task4/validate_events.py
  <python> apps/desktop/tests/task4/validate_events.py --root .

退出码：0 全部通过；1 存在 FAIL 行或文件不可读。
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

SCHEMA_VERSION = 1
DOCUMENT = "events_24"
EVENT_COUNT = 24
GROUP_SIZE = 4

EXPECTED_GROUPS = ("trade", "border", "livelihood", "talent", "disaster", "legacy")
GROUP_NAMES = {
    "trade": "贸易",
    "border": "边境",
    "livelihood": "民生",
    "talent": "人才",
    "disaster": "灾害",
    "legacy": "传承",
}

ALLOWED_RESOURCES = {
    "food",
    "wood",
    "stone",
    "ore",
    "population",
    "morale",
    "research_points",
}
ALLOWED_OPS = {"==", "!=", ">=", "<=", ">", "<"}
ALLOWED_SOURCES = {"original", "inspired:unciv", "inspired:wesnoth"}
STABLE_ID_RE = re.compile(r"^[a-z][a-z0-9_]{1,47}$")
EVENT_ID_RE = re.compile(r"^ev2_(trade|border|livelihood|talent|disaster|legacy)_[a-z0-9_]+$")
HAN_RE = re.compile(r"[\u4e00-\u9fff]")

# 资源中文名 → 资源键。长词在前，避免“粮食”只匹配到“粮”后漏掉风格一致性。
RESOURCE_WORDS = (
    ("研究点", "research_points"),
    ("粮食", "food"),
    ("木材", "wood"),
    ("石料", "stone"),
    ("矿石", "ore"),
    ("人口", "population"),
    ("士气", "morale"),
    ("粮", "food"),
    ("木", "wood"),
    ("石", "stone"),
    ("矿", "ore"),
)
_RESOURCE_PATTERN = "|".join(word for word, _ in RESOURCE_WORDS)
_LABELED_SIGN_RE = re.compile(
    rf"(?P<res>{_RESOURCE_PATTERN})\s*(?P<sign>[+\-])\s*(?P<num>\d+)"
)
_SIGN_LABELED_RE = re.compile(
    rf"(?P<sign>[+\-])\s*(?P<num>\d+)\s*(?:点|袋|筐|单位)?\s*(?P<res>{_RESOURCE_PATTERN})"
)
_UNSIGNED_LABELED_RE = re.compile(
    rf"(?P<num>\d+)\s*(?:点|袋|筐|单位)?\s*(?P<res>{_RESOURCE_PATTERN})"
)
_RESOURCE_NUM_RE = re.compile(
    rf"(?P<res>{_RESOURCE_PATTERN})\s*(?P<num>\d+)"
)
_BARE_SIGN_RE = re.compile(r"(?P<sign>[+\-])\s*(?P<num>\d+)")

BANNED_PHRASES = ("你将获得", "点击领取", "恭喜获得")
WIN_ABS_RE = re.compile(r"(?<![A-Za-z0-9_])[A-Za-z]:[\\/]")
UNC_RE = re.compile(r"\\\\[A-Za-z0-9_.\-]+\\")
URL_RE = re.compile(r"(?:https?://|file://|www\.)", re.IGNORECASE)
RUNTIME_TOKENS = ("prompt", "api_key", "apikey", "openai", "chatgpt")


def is_int(value) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def han_len(text: str) -> int:
    return len(HAN_RE.findall(text))


class Reporter:
    def __init__(self) -> None:
        self.ok_count = 0
        self.fail_count = 0

    def ok(self, message: str) -> None:
        self.ok_count += 1
        print(f"OK: {message}")

    def fail(self, message: str) -> None:
        self.fail_count += 1
        print(f"FAIL: {message}")

    def check(self, condition: bool, ok_message: str, fail_message: str) -> bool:
        if condition:
            self.ok(ok_message)
        else:
            self.fail(fail_message)
        return condition


def display(path: Path, root: Path) -> str:
    try:
        return str(path.relative_to(root))
    except ValueError:
        return path.name


def load_json(path: Path, root: Path, reporter: Reporter):
    label = display(path, root)
    if not path.is_file():
        reporter.fail(f"{label}: 文件不存在")
        return None
    try:
        text = path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as exc:
        reporter.fail(f"{label}: 无法按 UTF-8 读取（{exc}）")
        return None
    try:
        return json.loads(text)
    except json.JSONDecodeError as exc:
        reporter.fail(f"{label}: JSON 解析失败（{exc}）")
        return None


def int_values(mapping) -> set[int]:
    return {
        value
        for value in mapping.values()
        if isinstance(value, int) and not isinstance(value, bool)
    }


def extract_claims(text: str):
    """抽出文本里的数值承诺。

    返回 [(resource_key|None, '+'|'-'|None, number, snippet)]。
    先匹配“资源名 + 符号 + 数字”和“符号 + 数字 + 资源名”，再补无符号资源数字，
    最后收集未带资源名的裸符号数字；已覆盖的区间不重复计数。
    """
    claims = []
    spans = []

    def covered(start: int, end: int) -> bool:
        return any(not (end <= a or start >= b) for a, b in spans)

    for match in _LABELED_SIGN_RE.finditer(text):
        if covered(*match.span()):
            continue
        key = dict(RESOURCE_WORDS)[match.group("res")]
        claims.append((key, match.group("sign"), int(match.group("num")), match.group(0)))
        spans.append(match.span())

    for match in _SIGN_LABELED_RE.finditer(text):
        if covered(*match.span()):
            continue
        key = dict(RESOURCE_WORDS)[match.group("res")]
        claims.append((key, match.group("sign"), int(match.group("num")), match.group(0)))
        spans.append(match.span())

    for match in _UNSIGNED_LABELED_RE.finditer(text):
        if covered(*match.span()):
            continue
        key = dict(RESOURCE_WORDS)[match.group("res")]
        claims.append((key, None, int(match.group("num")), match.group(0)))
        spans.append(match.span())

    for match in _RESOURCE_NUM_RE.finditer(text):
        if covered(*match.span()):
            continue
        key = dict(RESOURCE_WORDS)[match.group("res")]
        claims.append((key, None, int(match.group("num")), match.group(0)))
        spans.append(match.span())

    for match in _BARE_SIGN_RE.finditer(text):
        if covered(*match.span()):
            continue
        claims.append((None, match.group("sign"), int(match.group("num")), match.group(0)))
        spans.append(match.span())

    return claims


def claim_is_backed(choice, key, sign, number) -> bool:
    costs = choice.get("costs", {})
    effects = choice.get("effects", {})
    if key is not None:
        if sign == "+":
            return is_int(effects.get(key)) and effects.get(key) == number
        if sign == "-":
            return is_int(costs.get(key)) and costs.get(key) == number
        return number in int_values(costs) or number in int_values(effects)
    if sign == "+":
        return number in int_values(effects)
    if sign == "-":
        return number in int_values(costs)
    return number in int_values(costs) or number in int_values(effects)


def check_choice_promises(event_id: str, choice: dict, reporter: Reporter) -> bool:
    before = reporter.fail_count
    choice_id = choice.get("id", "?")
    for field in ("preview", "feedback"):
        text = choice.get(field)
        if not isinstance(text, str) or not text.strip():
            continue
        for key, sign, number, snippet in extract_claims(text):
            if not claim_is_backed(choice, key, sign, number):
                where = "effects" if sign != "-" else "costs"
                key_text = key if key is not None else "任意资源"
                reporter.fail(
                    f"{event_id}.{choice_id}.{field}: 文本承诺「{snippet}」"
                    f"（{key_text} {sign or '±'}{number}）在 {where} 中找不到对应整数项"
                )
    return reporter.fail_count == before


def validate_conditions(conditions, label: str, schema: dict, reporter: Reporter) -> bool:
    before = reporter.fail_count
    if isinstance(conditions, dict):
        conditions = [conditions]
    if not isinstance(conditions, list) or not conditions:
        reporter.fail(f"{label}: conditions 必须是非空对象或非空列表")
        return False
    counter_fields = schema.get("counters", {}).get("fields", {})
    fact_types = schema.get("fact_types", {})
    for index, condition in enumerate(conditions):
        loc = f"{label}.conditions[{index}]"
        if not isinstance(condition, dict):
            reporter.fail(f"{loc}: 条件必须是对象")
            continue
        if "counter" in condition:
            counter = condition.get("counter")
            if counter not in counter_fields:
                reporter.fail(f"{loc}: 引用了 facts_schema 中不存在的计数器 {counter!r}")
            if condition.get("op") not in ALLOWED_OPS:
                reporter.fail(f"{loc}: 未知比较符 {condition.get('op')!r}")
            if not is_int(condition.get("value")):
                reporter.fail(f"{loc}: value 必须是整数")
        elif "fact" in condition:
            fact_type = condition.get("fact")
            if fact_type not in fact_types:
                reporter.fail(f"{loc}: 引用了 facts_schema 中不存在的事实类型 {fact_type!r}")
            if not is_int(condition.get("min_count")) or condition["min_count"] < 1:
                reporter.fail(f"{loc}: fact.min_count 必须是 >=1 的整数")
        elif "fact_absent" in condition:
            fact_type = condition.get("fact_absent")
            if fact_type not in fact_types:
                reporter.fail(f"{loc}: 引用了 facts_schema 中不存在的事实类型 {fact_type!r}")
        else:
            reporter.fail(f"{loc}: 条件必须含 counter、fact 或 fact_absent 之一")
    return reporter.fail_count == before


def validate_choice(event_id: str, choice, index: int, fact_types, reporter: Reporter) -> bool:
    before = reporter.fail_count
    loc = f"{event_id}.choices[{index}]"
    if not isinstance(choice, dict):
        reporter.fail(f"{loc}: choice 必须是对象")
        return False

    choice_id = choice.get("id")
    if not isinstance(choice_id, str) or not choice_id.strip():
        reporter.fail(f"{loc}: 缺少非空 id")
    elif not STABLE_ID_RE.match(choice_id):
        reporter.fail(f"{loc}: id {choice_id!r} 不是稳定的 snake_case ID")
    else:
        loc = f"{event_id}.{choice_id}"

    label = choice.get("label")
    if not isinstance(label, str) or not label.strip():
        reporter.fail(f"{loc}: 缺少非空 label")
    elif han_len(label) > 10:
        reporter.fail(f"{loc}: label 超过 10 个汉字（{han_len(label)}）")

    preview = choice.get("preview")
    if not isinstance(preview, str) or not preview.strip():
        reporter.fail(f"{loc}: 缺少非空 preview")
    feedback = choice.get("feedback")
    if not isinstance(feedback, str) or not feedback.strip():
        reporter.fail(f"{loc}: 缺少非空 feedback")

    costs = choice.get("costs")
    if not isinstance(costs, dict):
        reporter.fail(f"{loc}.costs: 必须是对象（可为空对象）")
    else:
        for resource, amount in costs.items():
            rloc = f"{loc}.costs.{resource}"
            if resource not in ALLOWED_RESOURCES:
                reporter.fail(f"{rloc}: 资源键只允许 {sorted(ALLOWED_RESOURCES)}")
            if not is_int(amount) or amount <= 0:
                reporter.fail(f"{rloc}: costs 数值必须是正整数")

    effects = choice.get("effects")
    if not isinstance(effects, dict):
        reporter.fail(f"{loc}.effects: 必须是对象（可为空对象）")
    else:
        for key, amount in effects.items():
            rloc = f"{loc}.effects.{key}"
            if key in ALLOWED_RESOURCES:
                # 资源键：只接受正整数收益；惩罚写进 costs。
                if not is_int(amount) or amount <= 0:
                    reporter.fail(f"{rloc}: 资源效果必须是正整数；惩罚请写进 costs")
            else:
                # 非资源键：视为稳定 ID 类效果，值必须是稳定 ID 字符串。
                if not STABLE_ID_RE.match(key):
                    reporter.fail(f"{rloc}: 非资源效果键必须是稳定的 snake_case ID")
                if not isinstance(amount, str) or not STABLE_ID_RE.match(amount):
                    reporter.fail(f"{rloc}: 非资源效果的值必须是稳定 ID 字符串")

    facts = choice.get("facts")
    if not isinstance(facts, list) or not facts:
        reporter.fail(f"{loc}.facts: 必须是非空事实类型列表")
    else:
        seen = set()
        for fact_type in facts:
            if not isinstance(fact_type, str):
                reporter.fail(f"{loc}.facts: 事实类型必须是字符串")
            elif fact_type not in fact_types:
                reporter.fail(f"{loc}.facts: 事实类型 {fact_type!r} 不在 facts_schema.json 中")
            elif fact_type in seen:
                reporter.fail(f"{loc}.facts: 事实类型重复 {fact_type!r}")
            else:
                seen.add(fact_type)

    if reporter.fail_count == before:
        check_choice_promises(event_id, choice, reporter)
    return reporter.fail_count == before


def validate_event(event, index: int, schema: dict, fact_types, reporter: Reporter) -> bool:
    before = reporter.fail_count
    loc = f"events[{index}]"
    if not isinstance(event, dict):
        reporter.fail(f"{loc}: 事件必须是对象")
        return False

    event_id = event.get("id")
    if not isinstance(event_id, str) or not event_id.strip():
        reporter.fail(f"{loc}: 缺少非空 id")
        return False
    loc = event_id

    group = event.get("group")
    if group not in EXPECTED_GROUPS:
        reporter.fail(f"{loc}: 未知 group {group!r}")
    if not EVENT_ID_RE.match(event_id):
        reporter.fail(f"{loc}: id 必须形如 ev2_<group>_<name>，且 group 取六组之一")
    else:
        id_group = event_id.split("_")[1]
        if group in EXPECTED_GROUPS and id_group != group:
            reporter.fail(f"{loc}: ID 前缀 {id_group!r} 与 group {group!r} 不一致")

    title = event.get("title")
    if not isinstance(title, str) or not title.strip():
        reporter.fail(f"{loc}: 缺少非空 title")
    elif han_len(title) > 14:
        reporter.fail(f"{loc}: title 超过 14 个汉字（{han_len(title)}）")

    text = event.get("text")
    if not isinstance(text, str) or not text.strip():
        reporter.fail(f"{loc}: 缺少非空 text")
    else:
        text_len = han_len(text)
        if not (60 <= text_len <= 140):
            reporter.fail(f"{loc}: text 汉字数 {text_len} 不在 60–140 之间")
        for phrase in BANNED_PHRASES:
            if phrase in text:
                reporter.fail(f"{loc}: text 出现空话套话 {phrase!r}")

    validate_conditions(event.get("conditions"), loc, schema, reporter)

    weight = event.get("weight")
    if not is_int(weight) or not (1 <= weight <= 10):
        reporter.fail(f"{loc}: weight 必须是 1–10 的整数，实际 {weight!r}")

    cooldown = event.get("cooldown_months")
    if not is_int(cooldown) or cooldown < 0:
        reporter.fail(f"{loc}: cooldown_months 必须是 >=0 的整数，实际 {cooldown!r}")

    deadline = event.get("deadline_months")
    if not is_int(deadline) or deadline < 1:
        reporter.fail(f"{loc}: deadline_months 必须是 >=1 的整数，实际 {deadline!r}")

    choices = event.get("choices")
    if not isinstance(choices, list) or len(choices) < 2:
        reporter.fail(f"{loc}: choices 至少需要 2 个")
        choices = choices if isinstance(choices, list) else []

    choice_ids = []
    for choice_index, choice in enumerate(choices):
        if isinstance(choice, dict) and isinstance(choice.get("id"), str):
            choice_ids.append(choice["id"])
        validate_choice(event_id, choice, choice_index, fact_types, reporter)

    default_choice = event.get("default_choice")
    if not isinstance(default_choice, str) or not default_choice:
        reporter.fail(f"{loc}: 缺少 default_choice")
    elif default_choice not in choice_ids:
        reporter.fail(f"{loc}: default_choice {default_choice!r} 不是任一 choice id")
    if len(choice_ids) != len(set(choice_ids)):
        reporter.fail(f"{loc}: choice id 重复")

    tags = event.get("tags")
    if not isinstance(tags, list) or any(not isinstance(tag, str) for tag in tags):
        reporter.fail(f"{loc}: tags 必须是字符串列表（可为空）")

    source = event.get("source")
    if source not in ALLOWED_SOURCES:
        reporter.fail(f"{loc}: source 必须是 original/inspired:unciv/inspired:wesnoth，实际 {source!r}")

    notes = event.get("notes")
    if notes is not None and (not isinstance(notes, str) or not notes.strip()):
        reporter.fail(f"{loc}: notes 若存在必须是非空字符串")

    return reporter.fail_count == before


def collect_texts(value, loc: str, strings, keys) -> None:
    if isinstance(value, str):
        strings.append((loc, value))
    elif isinstance(value, dict):
        for key, item in value.items():
            keys.append((loc, key))
            collect_texts(item, f"{loc}.{key}", strings, keys)
    elif isinstance(value, list):
        for index, item in enumerate(value):
            collect_texts(item, f"{loc}[{index}]", strings, keys)


def scan_runtime_traces(strings, keys, reporter: Reporter) -> bool:
    before = reporter.fail_count
    for loc, text in strings:
        if WIN_ABS_RE.search(text):
            reporter.fail(f"text_scan: {loc}: 出现盘符绝对路径")
        if UNC_RE.search(text):
            reporter.fail(f"text_scan: {loc}: 出现 UNC 绝对路径")
        if URL_RE.search(text):
            reporter.fail(f"text_scan: {loc}: 出现网络地址")
        lowered = text.lower()
        for token in RUNTIME_TOKENS:
            if token in lowered:
                reporter.fail(f"text_scan: {loc}: 出现运行时/外部依赖痕迹 {token!r}")
    for loc, key in keys:
        lowered = key.lower()
        for token in RUNTIME_TOKENS:
            if token in lowered:
                reporter.fail(f"text_scan: {loc}: 字段名含运行时痕迹 {token!r}")
    return reporter.fail_count == before


def validate_events_doc(doc, schema: dict, reporter: Reporter) -> bool:
    before = reporter.fail_count

    if not isinstance(doc, dict):
        reporter.fail("events_24: 顶层必须是 JSON 对象")
        return False

    reporter.check(
        doc.get("schema_version") == SCHEMA_VERSION,
        f"events_24: schema_version={SCHEMA_VERSION}",
        f"events_24: schema_version 必须为 {SCHEMA_VERSION}，实际 {doc.get('schema_version')!r}",
    )
    reporter.check(
        doc.get("document") == DOCUMENT,
        f"events_24: document={DOCUMENT}",
        f"events_24: document 必须为 {DOCUMENT!r}，实际 {doc.get('document')!r}",
    )

    groups = doc.get("groups")
    group_names = list(groups) if isinstance(groups, dict) else []
    reporter.check(
        isinstance(groups, dict) and set(groups) == set(EXPECTED_GROUPS),
        f"groups: 六组齐备 {list(EXPECTED_GROUPS)}",
        f"groups: 键必须恰好是 {list(EXPECTED_GROUPS)}，实际 {group_names}",
    )
    if isinstance(groups, dict):
        for group in EXPECTED_GROUPS:
            entry = groups.get(group)
            if not isinstance(entry, dict):
                reporter.fail(f"groups.{group}: 必须是对象")
                continue
            if entry.get("name") != GROUP_NAMES[group]:
                reporter.fail(
                    f"groups.{group}: name 应为 {GROUP_NAMES[group]!r}，实际 {entry.get('name')!r}"
                )
            if entry.get("count") != GROUP_SIZE:
                reporter.fail(f"groups.{group}: count 应为 {GROUP_SIZE}，实际 {entry.get('count')!r}")

    events = doc.get("events")
    if not isinstance(events, list):
        reporter.fail("events: 必须是列表")
        return False
    reporter.check(
        len(events) == EVENT_COUNT,
        f"events: 共 {EVENT_COUNT} 条",
        f"events: 必须正好 {EVENT_COUNT} 条，实际 {len(events)}",
    )

    seen_ids = {}
    for index, event in enumerate(events):
        if isinstance(event, dict):
            event_id = event.get("id")
            if isinstance(event_id, str):
                if event_id in seen_ids:
                    reporter.fail(f"events[{index}]: 事件 ID 重复 {event_id!r}（另见 {seen_ids[event_id]}）")
                else:
                    seen_ids[event_id] = index

    fact_types = schema.get("fact_types", {})
    group_counts = {group: 0 for group in EXPECTED_GROUPS}
    group_inspired = {group: 0 for group in EXPECTED_GROUPS}
    source_counts = {source: 0 for source in ALLOWED_SOURCES}
    titles = {}

    for index, event in enumerate(events):
        passed = validate_event(event, index, schema, fact_types, reporter)
        if not isinstance(event, dict):
            continue
        event_id = event.get("id", f"events[{index}]")
        group = event.get("group")
        if group in group_counts:
            group_counts[group] += 1
        source = event.get("source")
        if source in source_counts:
            source_counts[source] += 1
            if source != "original" and group in group_inspired:
                group_inspired[group] += 1
        title = event.get("title")
        if isinstance(title, str):
            if title in titles:
                reporter.fail(f"{event_id}: title 与 {titles[title]} 重复 {title!r}")
            else:
                titles[title] = event_id
        if passed:
            reporter.ok(f"{event_id}: 结构、条件、事实类型与文字承诺通过")

    bad_groups = [
        f"{group}={group_counts[group]}" for group in EXPECTED_GROUPS if group_counts[group] != GROUP_SIZE
    ]
    reporter.check(
        not bad_groups,
        f"分组: 六组各 {GROUP_SIZE} 条（{', '.join(f'{g}={group_counts[g]}' for g in EXPECTED_GROUPS)}）",
        f"分组: 每组必须 {GROUP_SIZE} 条，实际 {bad_groups}",
    )

    uncovered = [group for group in EXPECTED_GROUPS if group_inspired[group] < 1]
    reporter.check(
        not uncovered,
        "来源: 六组均至少 1 条非 original 事件，"
        f"inspired:unciv={source_counts['inspired:unciv']}、"
        f"inspired:wesnoth={source_counts['inspired:wesnoth']}、"
        f"original={source_counts['original']}",
        f"来源: 以下分组没有非 original 事件 {uncovered}；若确实不足 6 组需在 README 说明",
    )

    strings = []
    keys = []
    collect_texts(doc, "events_24", strings, keys)
    if scan_runtime_traces(strings, keys, reporter):
        reporter.ok(
            f"text_scan: {len(strings)} 条字符串、{len(keys)} 个字段名通过"
            "（盘符/UNC/网络地址/prompt/api_key 等运行时痕迹）"
        )

    return reporter.fail_count == before


def find_root(explicit: Path | None) -> Path:
    if explicit is not None:
        return explicit.expanduser().resolve()
    here = Path(__file__).resolve()
    for parent in here.parents:
        if (parent / "apps" / "desktop" / "data" / "narrative").is_dir():
            return parent
    return Path.cwd().resolve()


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="试玩版2.1 24 事件数据静态校验器（不启动引擎）")
    parser.add_argument("--root", type=Path, default=None, help="仓库根目录，默认自动定位")
    args = parser.parse_args(argv)

    root = find_root(args.root)
    reporter = Reporter()
    print(f"INFO: ROOT={root}")
    print("INFO: 静态校验，只读 events_24.json 与 facts_schema.json；不启动 Godot、不结算")

    narrative = root / "apps" / "desktop" / "data" / "narrative"
    events_path = narrative / "events_24.json"
    schema_path = narrative / "facts_schema.json"

    schema = load_json(schema_path, root, reporter)
    events_doc = load_json(events_path, root, reporter)
    if events_doc is not None:
        reporter.ok("events_24.json: JSON 解析通过")
    if schema is None:
        reporter.fail("facts_schema.json: 无法读取，无法校验事实类型")
    else:
        reporter.ok("facts_schema.json: 已载入事实类型契约")

    if events_doc is not None and schema is not None:
        if isinstance(schema, dict) and isinstance(schema.get("fact_types"), dict):
            validate_events_doc(events_doc, schema, reporter)
        else:
            reporter.fail("facts_schema.json: 缺少 fact_types 对象")

    print(f"SUMMARY: OK={reporter.ok_count} FAIL={reporter.fail_count}")
    return 0 if reporter.fail_count == 0 else 1


if __name__ == "__main__":
    if hasattr(sys.stdout, "reconfigure"):
        try:
            sys.stdout.reconfigure(encoding="utf-8", errors="replace")
        except Exception:
            pass
    sys.exit(main())
