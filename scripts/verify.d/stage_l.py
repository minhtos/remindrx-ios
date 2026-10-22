#!/usr/bin/env python3
"""RemindRx Stage L: local, source-level checks (PLAN.md §4.2). Stdlib only.

These are TEXT HEURISTICS. Nothing here builds, compiles, or runs tests; the only
build/test evidence for this project is a green GitHub Actions macOS run.

Usage: python3 -I stage_l.py <project-root>      (called by ../verify)
"""
import hashlib
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
APP, TESTS = 'MedReminder', 'MedReminderTests'   # Stage D (rename) updates these
ALLOWED_BUNDLE_PREFIXES = ('com.minhtos.',)      # Minh's real prefix (Prompt N)
SKIP_DIRS = {'.git', '.work', '.claude', 'DerivedData', '.build', '__pycache__'}


# --------------------------------------------------------------------------- reporting

class Report:
    def __init__(self):
        self.rows = []

    def add(self, status, check, detail=''):
        self.rows.append((status, check, detail))
        print(f'[{status}] {check}' + (f' — {detail}' if detail else ''))

    def failed(self):
        return any(s == 'FAIL' for s, _, _ in self.rows)


# --------------------------------------------------------------------------- swift lexing

_STR_OPEN = re.compile(r'(#*)("""|")')


def strip_swift(src):
    """Blank out comments and string-literal text (keeping newlines and string
    interpolations), so brace counting and identifier scans see code only.
    Returns (code, errors)."""
    out, errors = [], []
    i, n = 0, len(src)
    stack = [['code', 0]]          # code frames track '(' depth; str frames: ['str', hashes, triple]

    def blank(s):
        out.extend('\n' if ch == '\n' else ' ' for ch in s)

    while i < n:
        top, c = stack[-1], src[i]
        if top[0] == 'code':
            if src.startswith('//', i):
                j = src.find('\n', i)
                j = n if j < 0 else j
                blank(src[i:j]); i = j; continue
            if src.startswith('/*', i):
                depth, j = 1, i + 2
                while j < n and depth:
                    if src.startswith('/*', j): depth, j = depth + 1, j + 2
                    elif src.startswith('*/', j): depth, j = depth - 1, j + 2
                    else: j += 1
                if depth:
                    errors.append('unterminated block comment')
                blank(src[i:j]); i = j; continue
            if c in '#"':
                m = _STR_OPEN.match(src, i)
                if m:
                    stack.append(['str', len(m.group(1)), m.group(2) == '"""'])
                    blank(m.group(0)); i = m.end(); continue
            if c == '(':
                top[1] += 1
            elif c == ')':
                if len(stack) > 1 and top[1] == 0:   # end of \( ... ) interpolation
                    stack.pop(); blank(c); i += 1; continue
                top[1] -= 1
            out.append(c); i += 1; continue

        _, hashes, triple = top
        close = ('"""' if triple else '"') + '#' * hashes
        esc = '\\' + '#' * hashes
        if src.startswith(close, i):
            stack.pop(); blank(close); i += len(close); continue
        if src.startswith(esc, i):
            j = i + len(esc)
            if j < n and src[j] == '(':
                stack.append(['code', 0]); blank(src[i:j + 1]); i = j + 1; continue
            blank(src[i:j + 1]); i = j + 1; continue
        if c == '\n' and not triple:
            errors.append(f'unterminated string literal at line {src.count(chr(10), 0, i) + 1}')
            stack.pop()
        blank(c); i += 1
    if len(stack) > 1:
        errors.append('unterminated string literal or interpolation at end of file')
    return ''.join(out), errors


def bracket_problems(code):
    pairs, opener = {')': '(', ']': '[', '}': '{'}, []
    for idx, ch in enumerate(code):
        if ch in '([{':
            opener.append((ch, idx))
        elif ch in ')]}':
            if not opener or opener[-1][0] != pairs[ch]:
                return [f"unexpected '{ch}' at line {code.count(chr(10), 0, idx) + 1}"]
            opener.pop()
    return [f"unclosed '{ch}' from line {code.count(chr(10), 0, idx) + 1}" for ch, idx in opener[:3]]


PLACEHOLDERS = [
    (re.compile(r'^\s*//\s*\.{3}'), "'// ...' placeholder"),
    (re.compile(r'^\s*(\.{3}|…)\s*$'), "bare '...' line"),
    (re.compile(r'/\*\s*\.{3}\s*\*/'), "'/* ... */' placeholder"),
    (re.compile(r'rest of (the )?(code|file|implementation|view)', re.I), "'rest of the code' marker"),
    (re.compile(r'//.*\b(unchanged|same as (before|above)|existing code)\b', re.I), "'unchanged' marker"),
    (re.compile(r'\b(TODO|FIXME|XXX)\b'), 'TODO/FIXME stub'),
    (re.compile(r'<#.*?#>'), 'Xcode <#placeholder#>'),
    (re.compile(r'fatalError\(\s*"[^"]*(unimplemented|not implemented|todo)', re.I), 'fatalError("unimplemented")'),
    (re.compile(r'\bimplement (this|me|here|later)\b', re.I), "'implement me' marker"),
]


def truncation_findings(path, raw):
    """Problems that suggest a cut-off or placeholder-filled file."""
    probs = []
    try:
        src = raw.decode('utf-8')
    except UnicodeDecodeError as e:
        return [f'not valid UTF-8: {e}'], []
    if not src.strip():
        return ['empty file'], []
    code, lex_errors = strip_swift(src)
    probs += lex_errors + bracket_problems(code)
    for no, line in enumerate(src.splitlines(), 1):
        for rx, label in PLACEHOLDERS:
            if rx.search(line):
                probs.append(f'line {no}: {label}: {line.strip()[:80]}')
    warns = []
    if not src.endswith('\n'):
        warns.append('no trailing newline')
    last = code.rstrip()[-1:] if code.strip() else ''
    if last not in ('}', ')'):
        warns.append(f"last code character is {last!r}, not '}}' (possible truncation)")
    return probs, warns


# --------------------------------------------------------------------------- type cross-references

SDK_SYMBOLS = set('''
Int Int32 UInt8 UInt32 Double Float CGFloat Bool String Substring Character Array Set Dictionary
Optional Any AnyObject Self Error Never Void Hashable Equatable Comparable Codable Decodable Encodable
RawRepresentable CaseIterable Identifiable Sequence Collection Range ClosedRange Result Task
Element Value Decoder Encoder DecodingError LocalizedError NSObject NSRegularExpression NSRange
NSString NSNotFound URL URLRequest URLSession URLError HTTPURLResponse JSONEncoder JSONDecoder Data
Date DateFormatter DateComponents Calendar Locale TimeInterval UUID UserDefaults Bundle DispatchQueue
IndexSet CGImage CGImagePropertyOrientation
SwiftUI App Scene WindowGroup View Text Label Image Button ButtonStyle Configuration Color Font VStack
HStack ZStack Spacer TabView NavigationStack NavigationLink List Section ForEach Form TextField Picker
Stepper Toggle DatePicker DisclosureGroup EmptyView ScrollView TimelineView ContentUnavailableView
ProgressView Menu GeometryReader Capsule Circle RoundedRectangle DragGesture Binding State ToolbarItem
UIViewControllerRepresentable Context PhotosPicker PhotosPickerItem
ModelContext FetchDescriptor
UIColor UIImage Orientation UIApplication LaunchOptionsKey UIApplicationDelegate UINotificationFeedbackGenerator
UNUserNotificationCenter UNUserNotificationCenterDelegate UNNotificationAction UNNotificationCategory
UNMutableNotificationContent UNCalendarNotificationTrigger UNTimeIntervalNotificationTrigger
UNNotificationRequest UNNotification UNNotificationResponse UNNotificationPresentationOptions
VNRecognizeTextRequest VNRecognizedTextObservation VNImageRequestHandler VNDocumentCameraViewController
VNDocumentCameraViewControllerDelegate VNDocumentCameraScan
XCTestCase XCTAssertEqual XCTAssertTrue XCTAssertFalse XCTAssertNil XCTAssertNotNil
XCTAssertThrowsError XCTAssertNoThrow
'''.split())

_DECL = re.compile(r'\b(class|struct|enum|protocol|actor|typealias)\s+([A-Z]\w*)')
_GENERIC = re.compile(r'\b(?:class|struct|enum|func|extension)\s+\w+\s*<([^>]*)>')
_EXT = re.compile(r'\bextension\s+([A-Z]\w*)')
_IDENT = re.compile(r'(?<![@#\w.])([A-Z]\w*)|(?<=\.)([A-Z]\w*)')
_IMPORT = re.compile(r'^\s*(?:@testable\s+)?import\s+(\w+)', re.M)


def type_xref(files):
    """files: {relpath: source}. Returns (declared {name: [(file, depth)]}, unresolved
    {name: [file]}, cross-file uses {name: set(files)}, testable imports [(file, module)])."""
    declared, refs, testable = {}, {}, []
    for rel, src in files.items():
        code, _ = strip_swift(src)
        testable += [(rel, m) for m in re.findall(r'@testable\s+import\s+(\w+)', src)]
        code = _IMPORT.sub('', code)
        for m in _DECL.finditer(code):
            depth = code.count('{', 0, m.start()) - code.count('}', 0, m.start())
            declared.setdefault(m.group(2), []).append((rel, depth))
        for m in _GENERIC.finditer(code):
            for p in m.group(1).split(','):
                name = p.split(':')[0].strip()
                if name:
                    declared.setdefault(name, []).append((rel, -1))
        for m in _IDENT.finditer(code):
            name = m.group(1) or m.group(2)
            refs.setdefault(name, set()).add(rel)
    unresolved = {k: sorted(v) for k, v in refs.items() if k not in declared and k not in SDK_SYMBOLS}
    cross = {}
    for name, users in refs.items():
        homes = {f for f, _ in declared.get(name, [])}
        others = users - homes
        if homes and others:
            cross[name] = others
    return declared, unresolved, cross, testable


# --------------------------------------------------------------------------- yaml subset

def _scalar(v):
    v = v.strip()
    if v.startswith('[') and v.endswith(']'):
        inner = v[1:-1].strip()
        return [_scalar(x) for x in inner.split(',')] if inner else []
    if v == '{}':
        return {}
    if len(v) >= 2 and v[0] == v[-1] and v[0] in '"\'':
        return v[1:-1]
    return v


def _block(lines, idx, indent):
    obj = None
    while idx < len(lines):
        ind, text = lines[idx]
        if ind < indent:
            break
        if ind > indent:
            raise ValueError(f'unexpected indentation: {text!r}')
        if text.startswith('- '):
            obj = [] if obj is None else obj
            item = text[2:]
            if re.match(r'^[^\s\[\]{}"\']+:(\s|$)', item):
                lines[idx] = (ind + 2, item)
                val, idx = _block(lines, idx, ind + 2)
                obj.append(val)
            else:
                obj.append(_scalar(item)); idx += 1
            continue
        key, sep, rest = text.partition(':')
        if not sep:
            raise ValueError(f'expected "key: value": {text!r}')
        obj = {} if obj is None else obj
        if rest.strip():
            obj[key.strip()] = _scalar(rest); idx += 1
        elif idx + 1 < len(lines) and (lines[idx + 1][0] > ind or
                                       (lines[idx + 1][0] == ind and lines[idx + 1][1].startswith('- '))):
            obj[key.strip()], idx = _block(lines, idx + 1, lines[idx + 1][0])
        else:
            obj[key.strip()] = None; idx += 1
    return obj, idx


def load_yaml(text):
    """PyYAML if installed; otherwise a block-mapping/flow-list subset parser (weaker)."""
    try:
        import yaml
        return yaml.safe_load(text), 'PyYAML'
    except ImportError:
        pass
    lines = []
    for raw in text.splitlines():
        stripped = re.sub(r'\s+#.*$', '', raw).rstrip()
        if stripped.strip() and not stripped.lstrip().startswith('#'):
            lines.append((len(stripped) - len(stripped.lstrip()), stripped.strip()))
    obj, _ = _block(lines, 0, 0)
    return obj, 'subset parser (PyYAML not installed; weaker)'


# --------------------------------------------------------------------------- helpers

def walk(root):
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
        for f in sorted(filenames):
            p = os.path.join(dirpath, f)
            yield os.path.relpath(p, root), p


def sha256(path):
    with open(path, 'rb') as fh:
        return hashlib.sha256(fh.read()).hexdigest()


def read(root, rel):
    with open(os.path.join(root, rel), encoding='utf-8') as fh:
        return fh.read()


def swift_files(root):
    return {rel: read(root, rel) for rel, _ in walk(root) if rel.endswith('.swift')}


def line_of(src, idx):
    return src.count('\n', 0, idx) + 1


# --------------------------------------------------------------------------- checks

def check_manifest(root, rep):
    path = os.path.join(HERE, 'manifest.txt')
    if not os.path.exists(path):
        rep.add('FAIL', 'manifest', 'scripts/verify.d/manifest.txt missing'); return
    missing, changed, n = [], [], 0
    for line in open(path, encoding='utf-8'):
        if not line.strip() or line.startswith('#'):
            continue
        digest, rel = line.split(None, 1)
        rel, n = rel.strip(), n + 1
        p = os.path.join(root, rel)
        if not os.path.isfile(p):
            missing.append(rel)
        elif sha256(p) != digest:
            changed.append(rel)
    if missing:
        rep.add('FAIL', 'manifest: required paths', f'missing: {", ".join(missing)}')
    else:
        rep.add('PASS', 'manifest: required paths', f'{n} files present')
    if changed:
        rep.add('FAIL', 'manifest: hashes match import',
                f'hash differs from manifest.txt: {", ".join(changed)} (if intended, update manifest.txt in the same change)')
    elif not missing:
        rep.add('PASS', 'manifest: hashes match import', 'every listed file matches its manifest.txt hash')


def check_project_yml(root, rep):
    try:
        spec, how = load_yaml(read(root, 'project.yml'))
    except Exception as e:
        rep.add('FAIL', 'project.yml parses', str(e)); return
    rep.add('PASS' if 'PyYAML' in how else 'WARN', 'project.yml parses', how)
    targets = spec.get('targets') or {}
    probs = []
    if set(targets) != {APP, TESTS}:
        probs.append(f'targets are {sorted(targets)}, expected {[APP, TESTS]}')
    src_dirs = []
    for tname, t in targets.items():
        for s in t.get('sources') or []:
            s = s['path'] if isinstance(s, dict) else s
            src_dirs.append(s)
            if not os.path.exists(os.path.join(root, s)):
                probs.append(f'{tname}: sources path {s!r} missing')
    deps = [d.get('target') for d in (targets.get(TESTS, {}).get('dependencies') or []) if isinstance(d, dict)]
    if APP not in deps:
        probs.append(f'{TESTS} does not depend on {APP}')
    for sname, s in (spec.get('schemes') or {}).items():
        named = list(((s.get('build') or {}).get('targets') or {})) + list((s.get('test') or {}).get('targets') or [])
        probs += [f'scheme {sname} references unknown target {t}' for t in named if t not in targets]
    orphans = [rel for rel in swift_files(root) if not any(rel.startswith(d.rstrip('/') + '/') for d in src_dirs)]
    probs += [f'Swift file not covered by any target sources: {o}' for o in orphans]
    rep.add('FAIL' if probs else 'PASS', 'project.yml: sources/targets/schemes agree with tree',
            '; '.join(probs) or f'sources {src_dirs}; every .swift file covered')

    base = ((spec.get('settings') or {}).get('base') or {})
    proxy = base.get('LABEL_PROXY_URL', '<absent>')
    rep.add('PASS' if proxy == '' else 'FAIL', 'project.yml: LABEL_PROXY_URL is ""', f'value {proxy!r}')

    teams, bundles = [], []

    def scan(node):
        if isinstance(node, dict):
            for k, v in node.items():
                if k == 'DEVELOPMENT_TEAM' and v not in (None, ''):
                    teams.append(v)
                if k == 'PRODUCT_BUNDLE_IDENTIFIER':
                    bundles.append(v)
                scan(v)
        elif isinstance(node, list):
            for v in node:
                scan(v)
    scan(spec)
    rep.add('FAIL' if teams else 'PASS', 'project.yml: DEVELOPMENT_TEAM absent/empty', f'found {teams}' if teams else '')
    prefix = (spec.get('options') or {}).get('bundleIdPrefix', '')
    bad = [b for b in bundles if not b.startswith(ALLOWED_BUNDLE_PREFIXES)]
    if not (prefix + '.').startswith(ALLOWED_BUNDLE_PREFIXES):
        bad.append(f'bundleIdPrefix={prefix}')
    rep.add('FAIL' if bad else 'PASS', 'project.yml: bundle IDs use allowed prefix',
            f'bad: {bad}' if bad else f'{bundles} + bundleIdPrefix {prefix}')

    # Config/ decision (IMPORT.md): Info.plist + entitlements are XcodeGen-generated and gitignored.
    app = targets.get(APP, {})
    ignore = read(root, '.gitignore').splitlines() if os.path.exists(os.path.join(root, '.gitignore')) else []
    cprobs = []
    for key in ('info', 'entitlements'):
        blk = app.get(key) or {}
        p = blk.get('path')
        if not p:
            cprobs.append(f'{key}.path missing'); continue
        if not blk.get('properties'):
            cprobs.append(f'{key}.properties empty: XcodeGen would not generate {p}')
        if p not in ignore:
            cprobs.append(f'{p} is generated but not gitignored')
    rep.add('FAIL' if cprobs else 'PASS', 'project.yml: Config/ files generated by XcodeGen (decision a)',
            '; '.join(cprobs) or 'info + entitlements have properties blocks; both paths gitignored')


SECRET_PATTERNS = [
    (re.compile(r'\bsk-[A-Za-z0-9_-]{20,}'), 'API key (sk-...)'),
    (re.compile(r'\bAKIA[0-9A-Z]{16}\b'), 'AWS access key'),
    (re.compile(r'\bgh[pousr]_[A-Za-z0-9]{30,}'), 'GitHub token'),
    (re.compile(r'\bxox[abprs]-[A-Za-z0-9-]{10,}'), 'Slack token'),
    (re.compile(r'-----BEGIN [A-Z ]*PRIVATE KEY-----'), 'private key'),
    (re.compile(r'Bearer\s+[A-Za-z0-9._~+/-]{20,}'), 'bearer token'),
    (re.compile(r'(?i)\b(api[_-]?key|secret|password|token)\b\s*[:=]\s*["\'][^"\'\s]{8,}["\']'), 'hard-coded credential'),
    (re.compile(r'DEVELOPMENT_TEAM\s*[:=]\s*["\']?[A-Z0-9]{10}\b'), 'Apple Team ID'),
    (re.compile(r'[A-Za-z0-9._%+-]+@(?!example\.(com|org)\b)(?:icloud|me|mac|gmail|outlook|hotmail|yahoo)\.com\b', re.I),
     'personal / Apple ID email'),
]
FORBIDDEN_FILES = re.compile(r'(\.xcodeproj/|(^|/)xcuserdata/|(^|/)DerivedData/|\.(mobileprovision|p12|cer|p8|xcresult)$'
                             r'|(^|/)\.env(?!\.example$)[^/]*$)', re.I)
PHOTO = re.compile(r'\.(jpe?g|heic|png)$', re.I)
REQUIRED_IGNORES = ['*.xcodeproj', 'xcuserdata/', 'DerivedData/', '.build/', '.env*', '*.mobileprovision', '*.p12',
                    '*.cer', '*.p8', '*.xcresult', '.claude/verify-ok', '.claude/ci-green', '.work/', '*.heic',
                    'LabelPhotos/']


def check_hygiene(root, rep):
    files = list(walk(root))
    bad = [rel for rel, _ in files if FORBIDDEN_FILES.search(rel)]
    bad += [rel for rel, _ in files if PHOTO.search(rel) and '.xcassets/' not in rel]
    rep.add('FAIL' if bad else 'PASS', 'hygiene: no signing material / generated project / .env / label photos',
            f'found: {bad}' if bad else f'{len(files)} files scanned')
    hits = []
    for rel, p in files:
        try:
            text = open(p, encoding='utf-8').read()
        except (UnicodeDecodeError, OSError):
            continue
        for rx, label in SECRET_PATTERNS:
            for m in rx.finditer(text):
                hits.append(f'{rel}:{line_of(text, m.start())} {label}')
    rep.add('FAIL' if hits else 'PASS', 'hygiene: secrets regex scan', '; '.join(hits) or 'no matches')
    ignore = read(root, '.gitignore').splitlines() if os.path.exists(os.path.join(root, '.gitignore')) else []
    missing = [p for p in REQUIRED_IGNORES if p not in ignore]
    rep.add('FAIL' if missing else 'PASS', 'hygiene: .gitignore has required patterns (PLAN §3 Stage A-local)',
            f'missing: {" ".join(missing)}' if missing else '')


def check_truncation(root, rep):
    fails, warns, files = [], [], swift_files(root)
    for rel in files:
        probs, w = truncation_findings(rel, open(os.path.join(root, rel), 'rb').read())
        fails += [f'{rel}: {p}' for p in probs]
        warns += [f'{rel}: {x}' for x in w]
    rep.add('FAIL' if fails else 'PASS', 'truncation/placeholder heuristics',
            '; '.join(fails) or f'{len(files)} .swift files: brackets balanced, strings closed, no placeholders')
    if warns:
        rep.add('WARN', 'truncation: soft signals', '; '.join(warns))


# Each invariant: (description, file, regex). Grep-level guards against accidental edits;
# they do not prove behaviour (only the CI test run does).
INVARIANTS = [
    ('max 6 medications constant', f'{APP}/Models/Models.swift', r'static let maxMedications = 6\b'),
    ('max 8 slots/day constant', f'{APP}/Models/Models.swift', r'static let maxSlotsPerDay = 8\b'),
    ('validate() rejects >6 medications', f'{APP}/Models/ScheduleEngine.swift',
     r'specs\.count > ScheduleLimits\.maxMedications \{ throw ScheduleError\.tooManyMedications'),
    ('validate() rejects >8 slots on any weekday', f'{APP}/Models/ScheduleEngine.swift',
     r'n > ScheduleLimits\.maxSlotsPerDay \{ throw ScheduleError\.tooManySlots'),
    ('add-medication UI blocks at the cap', f'{APP}/Views/AddMedicationView.swift',
     r'meds\.count >= ScheduleLimits\.maxMedications'),
    # Notification budget (fix/notification-budget): replaces the old 56 slots + 8 snooze reserve scheme.
    ('iOS pending limit = 64', f'{APP}/Models/NotificationBudget.swift', r'static let systemLimit = 64\b'),
    ('internal pending cap = 60', f'{APP}/Models/NotificationBudget.swift', r'static let cap = 60\b'),
    ('dose reminder horizon = 3 days', f'{APP}/Models/NotificationBudget.swift', r'static let horizonDays = 3\b'),
    ('max 2 missed-dose nudges per dose', f'{APP}/Models/NotificationBudget.swift', r'static let maxNudgesPerDose = 2\b'),
    # End-of-horizon notice (feat/horizon-notice): one fixed id, so the never-evicted tiers stay at 57 <= 60.
    ('one end-of-horizon notice request', f'{APP}/Models/NotificationBudget.swift',
     r'static let maxHorizonNoticeRequests = 1\b'),
    ('priority tiers: dose > refill > follow-up', f'{APP}/Models/NotificationBudget.swift',
     r'case dose = 0\b[^\n]*\n\s*case refill = 1\b[^\n]*\n\s*case followUp = 2\b'),
    ('notification identifier is per slot (day-minute), not per drug', f'{APP}/Models/NotificationBudget.swift',
     r'id: "\\\(Reminder\.slotPrefix\)\\\(key\)-\\\(slot\.minute\)"'),
    ('every add goes through the budget gate', f'{APP}/Services/NotificationScheduler.swift',
     r'let kept = NotificationBudget\.admit\('),
    ('scan result goes to the review form (draft only, no insert)', f'{APP}/Views/AddMedicationView.swift',
     r'draft = MedicationDraft\(parsed: parsed\)'),
    ('review form Save is the only save trigger', f'{APP}/Views/AddMedicationView.swift', r'onSave: save\)'),
    ('Save disabled until the reviewed draft validates', f'{APP}/Views/MedicationFormView.swift',
     r'Button\("Save", action: onSave\)\.disabled\(!canSave\)'),
    # IMPORT.md finding F3 (fixed): an unreadable frequency stays nil all the way to the review form,
    # where the patient must choose one; nothing defaults it to once daily.
    ('parser leaves an unreadable frequency nil', f'{APP}/Services/LabelInterpreter.swift',
     r'var frequency: Frequency\?\s+// nil = could not tell'),
    ('remote reader rejects out-of-range frequencies (no clamping)', f'{APP}/Services/LabelInterpreter.swift',
     r'parsed\.frequency = Self\.frequency\(from: r\.frequency\)'),
    ('draft frequency is optional (never defaulted)', f'{APP}/Models/Models.swift',
     r'var frequency: Frequency\?\s+// nil = not chosen yet'),
    ('scanned draft keeps an unreadable frequency nil', f'{APP}/Models/Models.swift',
     r'frequency = parsed\.frequency\.flatMap \{ \$0\.isInRange \? \$0 : nil \}'),
    ('scanned draft requires explicit label confirmation', f'{APP}/Models/Models.swift',
     r'needsLabelConfirmation = true'),
    ('Medication(draft:) fails unless the draft is ready to save', f'{APP}/Models/Models.swift',
     r'init\?\(draft: MedicationDraft\) \{\s+guard draft\.isReadyToSave'),
    ('save() aborts when no Medication was created', f'{APP}/Views/AddMedicationView.swift',
     r'guard let draft, Self\.insert\(draft, into: context\) != nil else \{ return \}'),
    ('review form shows the unreadable-frequency notice', f'{APP}/Views/MedicationFormView.swift',
     r'We could not read how often to take this\. For your safety, we will not guess\.'),
    ('review form has the label-confirmation toggle', f'{APP}/Views/MedicationFormView.swift',
     r'Toggle\("I have checked these details against my label", isOn: \$draft\.confirmedAgainstLabel\)'),
]

# Frequency fallbacks that would turn "unknown" into a schedule. Must not appear in app code.
FREQUENCY_GUESSES = re.compile(r'\?\?\s*\.(?:timesDaily|everyHours|bedtime)\b|var frequency: Frequency = ')


def check_invariants(root, rep):
    for desc, rel, pattern in INVARIANTS:
        p = os.path.join(root, rel)
        src = read(root, rel) if os.path.exists(p) else ''
        hits = [line_of(src, m.start()) for m in re.finditer(pattern, src)]
        rep.add('PASS' if hits else 'FAIL', f'invariant: {desc}',
                f'{rel}:{",".join(map(str, hits))}' if hits else f'pattern not found in {rel}')
    # The review screen must be the only path that creates a Medication.
    files = swift_files(root)
    creators = [f'{rel}:{line_of(src, m.start())}' for rel, src in files.items()
                if rel.startswith(APP + '/') for m in re.finditer(r'\bMedication\(draft:', src)]
    ok = len(creators) == 1 and creators[0].startswith(f'{APP}/Views/AddMedicationView.swift')
    rep.add('PASS' if ok else 'FAIL', 'invariant: exactly one Medication(draft:) creation site, inside AddMedicationView.swift',
            ', '.join(creators) or 'none found')
    # Notification budget: one path to UNUserNotificationCenter. Requests are built in one place, and only
    # NotificationScheduler.swift adds them (the budget gate, plus the system adapter it calls).
    sched = f'{APP}/Services/NotificationScheduler.swift'
    builds, adds = ([f'{rel}:{line_of(code, m.start())}' for rel, src in files.items() if rel.startswith(APP + '/')
                     for code in [strip_swift(src)[0]] for m in re.finditer(rx, code)]
                    for rx in (r'\bUNNotificationRequest\(', r'\.add\('))
    ok = len(builds) == 1 and all(s.startswith(sched + ':') for s in builds + adds)
    rep.add('PASS' if ok else 'FAIL', 'invariant: notification requests are built and added only in NotificationScheduler.swift',
            f'built: {", ".join(builds) or "none"}; added: {", ".join(adds) or "none"}')
    guesses = [f'{rel}:{line_of(code, m.start())}' for rel, src in files.items() if rel.startswith(APP + '/')
               for code in [strip_swift(src)[0]] for m in FREQUENCY_GUESSES.finditer(code)]
    rep.add('FAIL' if guesses else 'PASS', 'invariant: no default/fallback frequency in app code',
            ', '.join(guesses) or 'no "?? .timesDaily"-style fallbacks or defaulted frequency properties')


def _front_matter(text):
    m = re.match(r'---\n(.*?)\n---\n', text, re.S)
    return m.group(1) if m else None


def _theme_block(src):
    code, _ = strip_swift(src)
    start = code.find('enum Theme {')
    if start < 0:
        return None
    depth = 0
    for idx in range(code.index('{', start), len(code)):
        depth += {'{': 1, '}': -1}.get(code[idx], 0)
        if depth == 0:
            return src[start:idx + 1]
    return None


def token_digests(root):
    fm = _front_matter(read(root, 'DESIGN.md'))
    theme = _theme_block(read(root, f'{APP}/Design/Theme.swift'))
    return {
        'DESIGN.md#front-matter': hashlib.sha256(fm.encode()).hexdigest() if fm else None,
        f'{APP}/Design/Theme.swift#enum-Theme': hashlib.sha256(theme.encode()).hexdigest() if theme else None,
    }


def check_design_tokens(root, rep):
    base_path = os.path.join(HERE, 'design-tokens.sha256')
    if not os.path.exists(base_path):
        rep.add('FAIL', 'design tokens: SHA lock', 'baseline scripts/verify.d/design-tokens.sha256 missing'); return
    baseline = dict(reversed(l.split(None, 1)) for l in open(base_path, encoding='utf-8')
                    if l.strip() and not l.startswith('#'))
    baseline = {k.strip(): v for k, v in baseline.items()}
    now = token_digests(root)
    drift = [k for k, v in now.items() if v is None or baseline.get(k) != v]
    rep.add('FAIL' if drift else 'PASS', 'design tokens: SHA lock (DESIGN.md front matter + enum Theme)',
            f'changed: {drift} — token changes need Minh\'s approval, then re-baseline' if drift else 'both match baseline')

    # Value agreement: DESIGN.md colors/spacing/radius/touch target == Theme.swift.
    design, theme = read(root, 'DESIGN.md'), read(root, f'{APP}/Design/Theme.swift')
    camel = lambda s: re.sub(r'-(\w)', lambda m: m.group(1).upper(), s)
    probs = []
    for name, light, dark in re.findall(r'^\s{2}([\w-]+):\s*\{\s*light:\s*"#(\w{6})",\s*dark:\s*"#(\w{6})"', design, re.M):
        m = re.search(rf'static let {camel(name)} = Color\(light: 0x(\w{{6}}), dark: 0x(\w{{6}})\)', theme)
        if not m or (m.group(1).lower(), m.group(2).lower()) != (light.lower(), dark.lower()):
            probs.append(f'color {name}')
    sp = re.search(r'^spacing:\s*\{([^}]*)\}', design, re.M)
    for k, v in re.findall(r'(\w+):\s*(\d+)', sp.group(1) if sp else ''):
        if not re.search(rf'enum Space \{{[^}}]*static let {k}: CGFloat = {v}\b', theme):
            probs.append(f'spacing {k}')
    rd = re.search(r'^rounded:\s*\{([^}]*)\}', design, re.M)
    for k, v in re.findall(r'(\w+):\s*(\d+)', rd.group(1) if rd else ''):
        if not re.search(rf'enum Radius \{{[^}}]*static let {k}: CGFloat = {v}\b', theme):
            probs.append(f'radius {k}')
    tt = re.search(r'^touch-target-min:\s*(\d+)', design, re.M)
    if not tt or not re.search(rf'static let touchMin: CGFloat = {tt.group(1)}\b', theme):
        probs.append('touch-target-min')
    rep.add('FAIL' if probs else 'PASS', 'design tokens: DESIGN.md values == Theme.swift',
            f'mismatch: {probs}' if probs else 'colors (light+dark), spacing, radius, touch target agree')

    views = {rel: src for rel, src in swift_files(root).items() if rel.startswith(f'{APP}/Views/')}
    lit = []
    for rel, src in views.items():
        code, _ = strip_swift(src)
        for rx, label in ((r'0x[0-9A-Fa-f]{6}\b|Color\(\s*red:|Color\(\s*hex:|UIColor\(', 'colour literal'),
                          (r'\.font\(\s*\.system\(\s*size:|Font\.system\(\s*size:', 'fixed font size')):
            lit += [f'{rel}:{line_of(code, m.start())} {label}' for m in re.finditer(rx, code)]
    rep.add('FAIL' if lit else 'PASS', 'design tokens: no hex colours / fixed font sizes in Views', '; '.join(lit) or '')


def check_rename_guard(root, rep):
    rep.add('SKIP', 'rename guard (no "MedReminder" outside allowlist)', 'enabled after Stage D / Prompt N')


def check_workflow(root, rep):
    rel = '.github/workflows/ios.yml'
    p = os.path.join(root, rel)
    if not os.path.exists(p):
        rep.add('FAIL', 'ios.yml sanity', f'{rel} missing'); return
    wf = read(root, rel)
    try:
        load_yaml(wf)
    except Exception as e:
        rep.add('FAIL', 'ios.yml parses', str(e))
    must = [
        (r'xcodegen generate', 'runs xcodegen generate'),
        (r'xcodebuild\s+test\b', 'runs xcodebuild test'),
        (rf'-scheme\s+{APP}\b', f'uses scheme {APP} (defined in project.yml)'),
        (r'CODE_SIGNING_ALLOWED=NO', 'builds without signing'),
        (r'runs-on:\s*macos', 'runs on a macOS runner'),
    ]
    probs = [label for rx, label in must if not re.search(rx, wf)]
    if re.search(r'\$\{\{\s*secrets\.', wf):
        probs.append('references secrets (none should be needed)')
    rep.add('FAIL' if probs else 'PASS', 'ios.yml sanity (hard requirements)',
            'missing: ' + '; '.join(probs) if probs else '; '.join(label for _, label in must))
    advice = []
    if re.search(r'runs-on:\s*macos-latest', wf):
        advice.append('runner is macos-latest (PLAN wants pinned macos-15)')
    if not re.search(r'xcode-select|setup-xcode|DEVELOPER_DIR', wf):
        advice.append('Xcode version not pinned')
    if re.search(r"name=iPhone \d+", wf):
        advice.append('simulator name hard-coded (breaks when runner images change)')
    if not re.search(r'GITHUB_STEP_SUMMARY|xcresult', wf):
        advice.append('no test-count summary / .xcresult upload, and nothing fails on 0 executed tests')
    if advice:
        rep.add('WARN', 'ios.yml: PLAN §4.2 shape not yet met (Stage C edits, validated on CI)', '; '.join(advice))


def main(root):
    root = os.path.abspath(root)
    print('Stage L — source-level text checks only. Nothing is built, compiled, or tested here.')
    print(f'root: {root}\n')
    rep = Report()
    for check in (check_manifest, check_project_yml, check_hygiene, check_truncation, check_invariants,
                  check_design_tokens, check_rename_guard, check_workflow):
        try:
            check(root, rep)
        except Exception as e:  # a crashing check is a failing check, never a silent pass
            rep.add('FAIL', check.__name__, f'check crashed: {type(e).__name__}: {e}')
    counts = {s: sum(1 for r in rep.rows if r[0] == s) for s in ('PASS', 'FAIL', 'WARN', 'SKIP')}
    print('\nStage L summary: ' + ', '.join(f'{v} {k}' for k, v in counts.items()))
    return 1 if rep.failed() else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, '..', '..')))
