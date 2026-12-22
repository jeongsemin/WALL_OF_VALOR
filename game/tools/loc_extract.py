#!/usr/bin/env python3
"""Collects every Korean text the game shows and checks the English translation.

Korean is the source language. The texts are the Loc.t("...") strings and the Korean values of
the name tables in scripts/, and the Korean strings in data/*.json (notes under keys starting
with "_" are skipped, as Loc.data skips them).

  python3 tools/loc_extract.py            list the texts missing from locale/en.po (exit 1 if any)
  python3 tools/loc_extract.py --update   also add the missing texts to en.po with an empty
                                          translation and drop the ones no longer used

It also checks that each translation keeps the placeholders (%s, %d, %.1f, %%) of its source in
the same order, and holds no Korean.
Run it from the game folder.
"""
import glob, json, re, sys

HANGUL = re.compile(r"[\uac00-\ud7a3]")
PLACEHOLDER = re.compile(r"%(?:%|[-+0#]*\d*(?:\.\d+)?[sdif])")
LITERAL = r'"((?:[^"\\]|\\.)*)"'


def unescape(s):
    return re.sub(r"\\(.)", lambda m: {"n": "\n", "t": "\t"}.get(m.group(1), m.group(1)), s)


def po_escape(s):
    return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\t", "\\t")


def from_code():
    out = []
    for f in sorted(glob.glob("scripts/**/*.gd", recursive=True)):
        if f.endswith("loc.gd"):
            continue
        in_table = False
        for line in open(f, encoding="utf-8"):
            code = line.split(" #")[0] if not line.lstrip().startswith("#") else ""
            for m in re.finditer(r"Loc\.t\(" + LITERAL + r"\)", code):
                out.append(unescape(m.group(1)))
            starts = re.match(r"const [A-Z_]+ := [\[{]", code)
            if starts and code.rstrip().endswith(("{", "[")):
                in_table = True
            elif in_table and code.startswith(("}", "]")):
                in_table = False
            if starts or in_table:  # name tables, translated where used
                for m in re.finditer(LITERAL, code):
                    if HANGUL.search(m.group(1)):
                        out.append(unescape(m.group(1)))
    return out


def from_data():
    out = []

    def walk(v):
        if isinstance(v, str):
            if HANGUL.search(v):
                out.append(v)
        elif isinstance(v, list):
            for x in v:
                walk(x)
        elif isinstance(v, dict):
            for k, x in v.items():
                if not str(k).startswith("_"):
                    walk(x)

    for f in sorted(glob.glob("data/*.json")):
        walk(json.load(open(f, encoding="utf-8")))
    return out


def read_po(path):
    entries, cur, key = {}, {}, None
    try:
        lines = open(path, encoding="utf-8").read().split("\n")
    except FileNotFoundError:
        return {}
    for line in lines + [""]:
        if line.startswith("msgid "):
            cur, key = {"msgid": json.loads(line[6:])}, "msgid"
        elif line.startswith("msgstr "):
            cur["msgstr"], key = json.loads(line[7:]), "msgstr"
        elif line.startswith('"') and key:
            cur[key] += json.loads(line)
        elif not line.strip() and cur.get("msgid"):
            entries[cur["msgid"]] = cur.get("msgstr", "")
            cur, key = {}, None
    return entries


def write_po(path, order, entries):
    with open(path, "w", encoding="utf-8") as f:
        f.write('msgid ""\nmsgstr ""\n"Language: en\\n"\n"Content-Type: text/plain; charset=UTF-8\\n"\n\n')
        for k in order:
            f.write('msgid "%s"\nmsgstr "%s"\n\n' % (po_escape(k), po_escape(entries.get(k, ""))))


def main():
    texts = list(dict.fromkeys(from_code() + from_data()))
    po = read_po("locale/en.po")
    missing = [t for t in texts if not po.get(t)]
    bad = []
    for t in texts:
        tr = po.get(t)
        if not tr:
            continue
        if PLACEHOLDER.findall(t) != PLACEHOLDER.findall(tr):
            bad.append("placeholders differ: %r -> %r" % (t, tr))
        if HANGUL.search(tr):
            bad.append("Korean left in the translation: %r" % tr)
    if "--update" in sys.argv:
        write_po("locale/en.po", texts, po)
    print("%d texts, %d translated, %d missing, %d problems" % (len(texts), len(texts) - len(missing), len(missing), len(bad)))
    for m in missing[:20]:
        print("  missing:", repr(m))
    for b in bad:
        print("  " + b)
    sys.exit(1 if missing or bad else 0)


if __name__ == "__main__":
    main()
