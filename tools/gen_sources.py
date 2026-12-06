#!/usr/bin/env python3
"""Generate what neither QuestieDB nor AtlasLoot holds about where recipes come from, for the pinned Forever
client (stdlib only): a scroll's named drops and their chances, the scrolls that are world drops, which NPC
trains a profession and how far, which reagents a gathering skill yields, which reagents creatures drop
often enough to loot, and which vendor items have limited stock. Who sells what, the quests, and every NPC's
name and place are read in game from the player's QuestieDB and AtlasLoot."""

import argparse
import re
import sys
import urllib.error
from collections import defaultdict

from forever_tools import wago
from gen_recipes import lua_string, threshold_ids
from gen_thresholds import BUILD, CACHE, ROOT, USER_AGENT, db2
from gen_trainer import (
    CLASSICDB_COMMIT,
    TEACH_BUILD,
    classicdb,
    dump_tables,
    parse_rows,
    spell_maps,
    teach_effects,
    trainable_rows,
)

OUTPUT = ROOT / "Data" / "Sources.lua"
RECIPE_DATA = ROOT / "Data" / "Recipes.lua"
TBCDB_COMMIT = "479882c899387322c007bd34aa2c3adfb713785c"
OBJECT_LOCALES_URL = f"https://raw.githubusercontent.com/cmangos/tbc-db/{TBCDB_COMMIT}/locales/OtherLocales.sql"
# CMaNGOS locale indices 1 through 8 in locales_gameobject. The dump predates ptBR.
OBJECT_LOCALES = ("koKR", "frFR", "deDE", "zhCN", "zhTW", "esES", "esMX", "ruRU")
REAGENT = re.compile(r"itemID = (\d+), quantity")
# Lock rows of type LOCK_KEY_SKILL name the gathering skill: 2 Herbalism, 3 Mining.
LOCK_KEY_SKILL = "2"
LOCK_SKILLS = {"2": 182, "3": 186}
SKINNING = 393
FISHING = 356
CHEST = "3"  # gameobject type; data0 is its lock, data1 its loot
# Herb and ore nodes new in WoW: Forever, which classic-db lacks and no client table ties to a lock.
# [gameobject entry] = (enUS name, gathering skill line, required skill, item it yields). The skill is Wowhead's
# Forever tooltip, https://nether.wowhead.com/forever/tooltip/object/<entry>; the yield is the item's Warcraft Wiki
# page, https://warcraft.wiki.gg/wiki/Demonsage and https://warcraft.wiki.gg/wiki/Heavy_Thorium_Ore; the item ID
# is wago.tools ItemSparse 1.60.1.71139.
FOREVER_NODES = {
    566779: ("Heavy Thorium Vein", 186, 300, 248815),
    566786: ("Demonsage", 182, 300, 248821),
}
# The reported Expert Tailoring service is absent at Timothy Worthington in Forever (#1148).
# Each row names an NPC, profession, and cap from the Classic Era source that Forever omits.
FOREVER_TRAINER_CAPS_REMOVED = {(11052, 197, 225)}
# Below this, a gathered item is a lucky find (gems in veins), not something to plan on.
GATHER_CHANCE = 10
# A creature's own part is a reagent, trade good or miscellaneous item; a potion, drink or recipe scroll is not.
LOOT_CLASSES = {"5", "7", "15"}
# Something this many creatures drop is farmable; one boss's or quest NPC's drop is a one-off.
LOOT_CREATURES = 3
# Skills that gather from a node: their reagents stay behind the profession. Skinning and fishing yield
# materials a creature also carries, which anyone can loot.
NODE_SKILLS = set(LOCK_SKILLS.values())
# A group's explicit chances may not sum past 100; the server allows this much rounding before it objects.
GROUP_CHANCE = 101
RECIPE_CLASS = "9"
DROPS_KEPT = 3
TABLES = (
    "item_template",
    "creature_loot_template",
    "reference_loot_template",
    "gameobject_template",
    "gameobject_loot_template",
    "skinning_loot_template",
    "fishing_loot_template",
    "npc_trainer",
    "npc_vendor",
)
# A scroll this many creatures drop is a world drop, not worth naming three of them. Measured:
# 211 scrolls drop from under 25 creatures (bosses, a dungeon's trash), world drops from 325-780.
WORLD_DROP = 100


def reagent_items():
    items = {int(m[1]) for m in REAGENT.finditer(RECIPE_DATA.read_text(encoding="utf-8"))}
    if not items:
        raise ValueError("No reagents in Data/Recipes.lua; run gen_recipes.py first")
    return items


def lock_requirements(locks):
    """[lock] = (gathering skill line, required skill), from the client's Lock DB2."""
    requirements = {}
    for row in locks:
        for i in range(8):
            if row[f"Type_{i}"] == LOCK_KEY_SKILL and row[f"_Index_{i}"] in LOCK_SKILLS:
                rank = int(row[f"Skill_{i}"])
                if rank < 0:
                    raise ValueError(f"Lock {row['ID']}: negative required skill {rank}")
                requirements[int(row["ID"])] = (LOCK_SKILLS[row[f"_Index_{i}"]], rank)
    return requirements


def gathered(tables, locks, items):
    """[reagent] = the gathering skill line that yields it at least GATHER_CHANCE% of the time.

    Herb and ore nodes, skinning and fishing all yield reagents. A reagent several skills yield keeps the
    lowest skill line, in the order Herbalism, Mining, Fishing, Skinning: the table has one source per
    reagent, and the offline data has no overlap to choose between. FOREVER_NODES yield their own item.
    """
    lock_skill = {lock: need[0] for lock, need in lock_requirements(locks).items()}
    references = defaultdict(list)
    for row in tables["reference_loot_template"]:
        references[int(row["entry"])].append(row)
    loot = defaultdict(list)
    for row in tables["gameobject_loot_template"]:
        loot[int(row["entry"])].append(row)
    sources = []  # (skill line, loot rows)
    for node in tables["gameobject_template"]:
        skill = node["type"] == CHEST and lock_skill.get(int(node["data0"]))
        if skill:
            sources.append((skill, loot.get(int(node["data1"]), [])))
    for table, skill in (("skinning_loot_template", SKINNING), ("fishing_loot_template", FISHING)):
        loot_by_entry = defaultdict(list)
        for row in tables[table]:
            loot_by_entry[int(row["entry"])].append(row)
        sources.extend((skill, rows) for rows in loot_by_entry.values())
    found = defaultdict(set)
    for _, skill, _, item in FOREVER_NODES.values():
        if item in items:
            found[item].add(skill)
    for skill, rows in sources:
        for item, share in loot_items(rows, references):
            if item in items and share * 100 >= GATHER_CHANCE:
                found[item].add(skill)
    return {item: min(skills) for item, skills in found.items()}


def looted_from(tables, items, node_gathered):
    """[reagent] = true when at least LOOT_CREATURES creatures drop it directly at GATHER_CHANCE% or more.

    Only a creature's own rows count: a reference pool is shared by many creatures and holds potions and
    world drops, not the parts a beast carries. A reagent Herbalism or Mining gathers from a node stays
    behind that profession; a reagent creatures carry is loot anyone can get, even when skinning or
    fishing also yields it.
    """
    classes = {int(row["entry"]): row["class"] for row in tables["item_template"]}
    creatures = defaultdict(list)
    for row in tables["creature_loot_template"]:
        creatures[int(row["entry"])].append(row)
    found = defaultdict(set)
    for entry, rows in creatures.items():
        for row, chance in loot_chances(rows):
            if int(row["mincountOrRef"]) < 0:
                continue
            item = int(row["item"])
            if chance < GATHER_CHANCE or item not in items:
                continue
            if item in node_gathered or classes.get(item) not in LOOT_CLASSES:
                continue
            found[item].add(entry)
    return {item for item, by in found.items() if len(by) >= LOOT_CREATURES}


def limited_stock(rows):
    """[item] = { [npc] = maxcount }: the npc_vendor rows that limit its stock, maxcount above 0."""
    counts = defaultdict(dict)
    for row in rows:
        maxcount = int(row["maxcount"] or 0)
        if maxcount > 0:
            item, npc = int(row["item"]), int(row["entry"])
            counts[item][npc] = max(counts[item].get(npc, 0), maxcount)
    return dict(sorted(counts.items()))


def parse_object_names(data):
    """Localized gameobject names from the pinned CMaNGOS locale dump, keyed by locale and entry."""
    prefix = "INSERT INTO `locales_gameobject` "
    names = {locale: {} for locale in OBJECT_LOCALES}
    for line in data.decode("utf-8-sig").splitlines():
        if not line.startswith(prefix):
            continue
        columns = line[len(prefix) : line.index(" VALUES ")].strip("()").replace("`", "").split(",")
        expected = ["entry", *(f"name_loc{i}" for i in range(1, len(OBJECT_LOCALES) + 1))]
        if columns[: len(expected)] != expected:
            raise ValueError("Unexpected locales_gameobject columns")
        for row in parse_rows(line):
            if len(row) != len(columns):
                raise ValueError("Unexpected locales_gameobject row width")
            for locale, name in zip(OBJECT_LOCALES, row[1 : len(expected)], strict=True):
                if name:
                    entry = int(row[0])
                    if entry in names[locale]:
                        raise ValueError(f"Duplicate object {entry} in {locale}")
                    names[locale][entry] = name
    if not all(names.values()):
        raise ValueError("Missing locales_gameobject names")
    return names


def object_names(**options):
    """Read the locale dump through the same pinned source cache as the other generation inputs."""
    data = wago.fetch(
        OBJECT_LOCALES_URL,
        CACHE / f"tbc-object-locales-{TBCDB_COMMIT[:7]}.sql",
        user_agent=USER_AGENT,
        timeout=120,
        validate=parse_object_names,
        **options,
    )
    return parse_object_names(data)


def node_skills(tables, locks, localized_names):
    """Gathering requirements by gameobject entry (GUID) and by exact name in each locale.

    The name is the fallback when the tooltip has no entry. Omit names shared by nodes asking different
    skills within a locale. A FOREVER_NODES entry or name that classic-db also has stops the run.
    """
    lock_rank = lock_requirements(locks)
    by_entry = {}
    english_names = {}
    nodes = [
        (int(node["entry"]), node["name"], lock_rank.get(int(node["data0"])))
        for node in tables["gameobject_template"]
        if node["type"] == CHEST
    ]
    supplied = {name for name, *_ in FOREVER_NODES.values()}
    taken = [(entry, name) for entry, name, _ in nodes if entry in FOREVER_NODES or name in supplied]
    if taken:
        raise ValueError(f"classic-db also has FOREVER_NODES nodes {taken}; leaving existing output untouched")
    nodes += [(entry, name, (skill, rank)) for entry, (name, skill, rank, _) in FOREVER_NODES.items()]
    for entry, name, need in nodes:
        # A lock asking no skill (quest plants, bushes) gives no skill-up to colour.
        if need and need[1] > 0:
            by_entry[entry] = need
            english_names[entry] = name

    by_name, shared = {}, []
    for locale, names in {"enUS": english_names, **localized_names}.items():
        found = defaultdict(set)
        for entry, need in by_entry.items():
            if name := names.get(entry):
                found[name].add(need)
        by_name[locale] = {name: next(iter(needs)) for name, needs in found.items() if len(needs) == 1}
        shared.extend((locale, name) for name, needs in found.items() if len(needs) > 1)
    return dict(sorted(by_entry.items())), by_name, sorted(shared)


def trainer_caps(trainer, teaches, rank_of):
    """[skill line][npc] = the rank caps that trainer teaches, lowest first. A trainer who teaches Artisan does
    not teach Expert: a rank step may only name one who lists that rank (#1057)."""
    caps = defaultdict(lambda: defaultdict(set))
    for entry, spell, _, skill, _, _ in trainable_rows(trainer):
        for taught in teaches.get(spell, ()):
            line_cap = rank_of.get(taught)
            if line_cap and line_cap[0] == skill and (entry, *line_cap) not in FOREVER_TRAINER_CAPS_REMOVED:
                caps[skill][entry].add(line_cap[1])
    if not caps:
        raise ValueError("No profession trainers resolved; leaving existing output untouched")
    return caps


def loot_chances(rows, group=0):
    """(row, chance %) per row one roll of the loot can give a player without its quest: all of it, or
    only the items of `group`. An item outside a group (group 0) and every reference rolls on its own, and the
    server drops a 0 there as it loads: it never rolls. The items sharing a group give one of them: 0 is an
    equal share of what the group's explicit chances leave."""
    groups = defaultdict(list)
    for row in rows:
        chance, own = float(row["ChanceOrQuestChance"]), int(row["groupid"])
        if own > 0 and int(row["mincountOrRef"]) > 0:
            groups[own].append((row, chance))
        elif group == 0 and chance > 0:
            yield row, chance
    for own, members in groups.items():
        if group not in (0, own):
            continue
        # A quest row (negative chance) takes its part of the group's roll like any other.
        explicit = sum(abs(chance) for _, chance in members)
        if explicit > GROUP_CHANCE:
            raise ValueError(f"Loot {members[0][0]['entry']} group {own} has chances summing to {explicit:g}%")
        shared = sum(chance == 0 for _, chance in members)
        for row, chance in members:
            if chance >= 0:
                yield row, chance or max(0.0, 100 - explicit) / shared


def loot_items(rows, refs, group=0, seen=frozenset()):
    """(item, chance 0-1) per item the loot rows can give, through referenced loot at its chance of rolling.
    A reference's group is the one group of the referenced loot it rolls (0 for all of it), and it rolls
    that maxcount times over: the chance is of the item turning up at least once."""
    for row, chance in loot_chances(rows, group):
        ref, share = -int(row["mincountOrRef"]), chance / 100
        if ref < 0:
            yield int(row["item"]), share
        elif ref not in seen:
            times = int(row["maxcount"])
            for item, inside in loot_items(refs[ref], refs, int(row["groupid"]), seen | {ref}):
                yield item, share * (1 - (1 - inside) ** times)


def scroll_drops(tables, scrolls):
    """Per scroll, {creature: chance %} through direct and referenced loot; and the world drops, scrolls
    that too many creatures drop to name or that only chests and containers hold."""
    refs, loot = defaultdict(list), defaultdict(list)
    for row in tables["reference_loot_template"]:
        refs[int(row["entry"])].append(row)
    for row in tables["creature_loot_template"]:
        loot[int(row["entry"])].append(row)

    def reached(rows, seen):
        for row in rows:
            ref = -int(row["mincountOrRef"])
            if ref > 0 and ref not in seen:
                seen.add(ref)
                reached(refs[ref], seen)
        return seen

    drops = defaultdict(dict)
    for entry, rows in loot.items():
        for item, share in loot_items(rows, refs):
            if item in scrolls and share > 0:
                drops[item][entry] = max(drops[item].get(entry, 0), share * 100)
    world = {item for item, by in drops.items() if len(by) > WORLD_DROP}
    creature_refs = set()
    for rows in loot.values():
        reached(rows, creature_refs)
    for ref in refs.keys() - creature_refs:
        world |= {int(row["item"]) for row in refs[ref] if int(row["item"]) in scrolls} - drops.keys()
    return {item: by for item, by in drops.items() if item not in world}, world


def scroll_items(ids, rows, teaches):
    """The recipe items that teach one of the recipes `ids`, at once or through a spell that teaches it."""
    scrolls = set()
    for item in rows:
        if item["class"] != RECIPE_CLASS:
            continue
        spells = {int(item[f"spellid_{k}"]) for k in range(1, 6)}
        if any(taught in ids for spell in spells for taught in teaches.get(spell, set()) | {spell}):
            scrolls.add(int(item["entry"]))
    if not scrolls:
        raise ValueError("No recipe items resolved; leaving existing output untouched")
    return scrolls


def generate(ids, tables, effect_rows, locks, localized_names):
    teaches, rank_of = spell_maps(effect_rows)
    drops, world = scroll_drops(tables, scroll_items(ids, tables["item_template"], teaches))
    items = reagent_items()
    gathered_items = gathered(tables, locks, items)
    node_gathered = {item for item, skill in gathered_items.items() if skill in NODE_SKILLS}
    return {
        "drops": {item: sorted(by.items(), key=lambda kv: (-kv[1], kv[0]))[:DROPS_KEPT] for item, by in drops.items()},
        "world": sorted(world),
        "trainers": {
            skill: sorted((npc, sorted(ranks)) for npc, ranks in caps.items())
            for skill, caps in trainer_caps(tables["npc_trainer"], teaches, rank_of).items()
        },
        "gathered": gathered_items,
        "looted": sorted(looted_from(tables, items, node_gathered)),
        "limited": limited_stock(tables["npc_vendor"]),
        **dict(
            zip(("node_entries", "nodes", "shared_nodes"), node_skills(tables, locks, localized_names), strict=True)
        ),
    }


def render(data):
    lines = [
        "-- Generated by tools/gen_sources.py. Do not edit.",
        f"-- Source: CMaNGOS classic-db {CLASSICDB_COMMIT} (GPL-3.0): item_template, creature_loot_template,",
        "-- reference_loot_template, npc_trainer, npc_vendor, gameobject(_loot)_template, skinning_loot_template,",
        "-- fishing_loot_template. Which item is a recipe scroll and which spell is a rank: wago.tools SpellEffect,",
        f"-- wow_classic_era {TEACH_BUILD}; gathering locks: wago.tools Lock, wow_classic_beta {BUILD}.",
        "-- Nodes new in WoW: Forever: FOREVER_NODES in tools/gen_sources.py (Wowhead tooltips, Warcraft Wiki).",
        "-- Ranks a Forever trainer does not teach: FOREVER_TRAINER_CAPS_REMOVED in tools/gen_sources.py (#1148).",
        f"-- Localized node names: CMaNGOS tbc-db {TBCDB_COMMIT}, locales_gameobject.",
        "-- Neither QuestieDB nor AtlasLoot holds these; all else about a recipe's sources is read from them.",
        f"-- scrolls with named drops={len(data['drops'])}, world drops={len(data['world'])}.",
        f"-- limited vendor rows={sum(len(vendors) for vendors in data['limited'].values())}.",
        "---@type string, SkillUpNamespace",
        "local _, ns = ...",
        "",
        "-- [scroll item] = { { npc, chance % } }: its likeliest named drops",
        "-- stylua: ignore",
        "ns.ScrollDrops = {",
    ]
    for item, rows in sorted(data["drops"].items()):
        lines.append(f"\t[{item}] = {{ " + ", ".join(f"{{ {e}, {round(c, 2):g} }}" for e, c in rows) + " },")
    lines += ["}", "", "-- [scroll item] = true: a world drop, too widely dropped to name", "-- stylua: ignore"]
    lines.append("ns.WorldDrops = {")
    lines += [f"\t[{item}] = true," for item in data["world"]]
    lines += [
        "}",
        "",
        "-- [skill line] = { { trainer npc, { rank caps it teaches } } }",
        "-- stylua: ignore",
        "ns.ProfessionTrainers = {",
    ]
    for skill, rows in sorted(data["trainers"].items()):
        lines.append(
            f"\t[{skill}] = {{ " + ", ".join(f"{{ {e}, {{ {', '.join(map(str, c))} }} }}" for e, c in rows) + " },"
        )
    lines += [
        "}",
        "",
        f"-- [reagent item] = gathering skill line that yields it ({GATHER_CHANCE}%+ of the time)",
        "-- stylua: ignore",
        "ns.GatheredBy = {",
    ]
    lines += [f"\t[{item}] = {skill}," for item, skill in sorted(data["gathered"].items())]
    lines += [
        "}",
        "",
        f"-- [reagent item] = true: {LOOT_CREATURES}+ creatures drop it directly ({GATHER_CHANCE}%+ of the time),",
        "-- so anyone can loot it",
        "-- stylua: ignore",
        "ns.LootedFrom = {",
    ]
    lines += [f"\t[{item}] = true," for item in data["looted"]]
    lines += [
        "}",
        "",
        "-- [item] = { [npc] = count }: the vendors whose npc_vendor row limits its stock (maxcount above 0)",
        "-- stylua: ignore",
        "ns.LimitedStock = {",
    ]
    for item, vendors in sorted(data["limited"].items()):
        row = ", ".join(f"[{npc}] = {count}" for npc, count in sorted(vendors.items()))
        lines.append(f"\t[{item}] = {{ {row} }},")
    lines += [
        "}",
        "",
        "-- [gameobject entry] = { gathering skill line, required skill }: classic-db's lock for the herb or ore node,",
        "-- the client's Lock DB2 for what that lock asks, or the node's FOREVER_NODES row. The tooltip's GUID names",
        "-- the entry in every language.",
        "-- stylua: ignore",
        "ns.NodeEntrySkills = {",
    ]
    lines += [f"\t[{entry}] = {{ {skill}, {rank} }}," for entry, (skill, rank) in data["node_entries"].items()]
    lines += [
        "}",
        "",
        "-- [locale][node name] = { gathering skill line, required skill }, for tooltips without an object GUID.",
        "-- A name shared by nodes asking different skills in the same locale is left out.",
        "-- stylua: ignore",
        "ns.NodeSkills = {",
    ]
    for locale, names in sorted(data["nodes"].items()):
        lines.append(f"\t{locale} = {{")
        lines.extend(
            f"\t\t[{lua_string(name)}] = {{ {skill}, {rank} }}," for name, (skill, rank) in sorted(names.items())
        )
        lines.append("\t},")
    lines.append("}")
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--refresh", action="store_true", help="redownload the pinned sources")
    mode.add_argument("--offline", action="store_true", help="use cached sources only")
    args = parser.parse_args()
    options = {"refresh": args.refresh, "offline": args.offline}
    data = generate(
        threshold_ids(),
        dump_tables(classicdb(**options), TABLES),
        teach_effects(**options),
        db2("Lock", ["ID"] + [f"{c}_{i}" for c in ("Type", "_Index", "Skill") for i in range(8)], **options),
        object_names(**options),
    )
    OUTPUT.write_text(render(data), encoding="utf-8")
    print(
        f"Wrote {OUTPUT.relative_to(ROOT)}: {len(data['drops'])} scrolls with named drops, "
        f"{len(data['world'])} world drops, {sum(map(len, data['trainers'].values()))} trainers, "
        f"{len(data['gathered'])} gathered reagents, {len(data['looted'])} lootable reagents, "
        f"{sum(len(vendors) for vendors in data['limited'].values())} limited vendor rows, "
        f"{len(data['node_entries'])} gathering node entries, {sum(map(len, data['nodes'].values()))} node names "
        f"(left out, shared by nodes asking different skills: {data['shared_nodes']})"
    )


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, urllib.error.URLError) as error:
        print(f"error: {error}", file=sys.stderr)
        sys.exit(1)
