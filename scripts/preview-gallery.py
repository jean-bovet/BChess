r"""Build and check BChess's screen gallery (planning/APP-5-gallery-scenarios.md).

The snapshot test (BChessGalleryTests/SnapshotGalleryTests) writes `<slug>.png`, `<slug>.dark.png` and
`manifest.json` into a directory; this script imports them into previews/ (gitignored) and builds
previews/index.html, one card per scenario with light and dark side by side, grouped as the manifest says.

    scripts/preview-gallery.py --import DIR [--partial]   # replace the gallery (--partial: only DIR's files, and
                                                          # the images of scenarios the manifest no longer has go)
    scripts/preview-gallery.py --import DIR --lang fr     # a language run: its PNGs into <platform>/fr/, nothing else
    scripts/preview-gallery.py --check                    # the full check: every scenario complete and correctly lit
    scripts/preview-gallery.py --check --only PATTERN [--platform P]   # the partial check: only an --only run's scenarios
    scripts/preview-gallery.py --coverage-views           # view types no scenario names (informational, prints only)
    scripts/preview-gallery.py --coverage XCRESULT        # the test run's app coverage: data/coverage.json and the page

`--coverage` reads a result bundle the caller made with a normal test run (the gallery runs use -enableCodeCoverage NO).
The cheapest run with app code is the Mac scheme:

    caffeinate -is buildlock --folder <dd> -- xcodebuild test -scheme "BChess (macOS)" -destination 'platform=macOS' \\
        -derivedDataPath <dd> -enableCodeCoverage YES -resultBundlePath <dd>/app-coverage.xcresult
    PREVIEW_GALLERY_OUT=previews/mac scripts/preview-gallery.py --coverage <dd>/app-coverage.xcresult

It takes the `BChess.app` target of `xcrun xccov view --report --json`, writes {covered, executable, measured, files}
(files least covered first, paths relative to the repo) and adds an "App coverage" section and a nav link to the page.
A bundle xccov cannot read, or without a `BChess.app` target: a message on stderr, exit 2, coverage.json untouched.

The gallery folder is previews/, or $PREVIEW_GALLERY_OUT (the Duo pass uses previews/duo, the iPad pass previews/ipad). Its layout: only
index.html at the top, the images in <platform>/ (the manifest entry's `platform`, default iphone; an image the
manifest does not name in other/), the manifest and coverage.json in data/. A folder with its own data/ is another
gallery (previews/duo inside previews/), never an image folder: a full import removes only the PNGs of the folders
the manifests name (and other/), the manifest and the page; any other file or folder stays. Every command first moves a flat gallery of an earlier version into the layout
(resumable: whatever is still at the top is moved by the next command).

A language run (`--lang fr`) is not part of the gallery: its PNGs are copied into <platform>/<lang>/ (the platform from the
run's manifest, as for an English import; where `app-store-screenshots` looks for a localized capture), and no manifest, no
page and no check changes. A full English import never deletes those folders (it removes only the PNGs directly in a
platform folder), and the check ignores them.

--check rebuilds the page, then fails on: a scenario missing either image, a stray PNG no scenario expects,
a duplicate slug, a light image that is dark or a dark image that is light (mean luminance against 0.45,
scripts/preview-luminance.swift), a dark image byte-identical to its light one, a blank image (one colour
everywhere), an image that cannot be decoded, an image not at its scenario's render size (the entry's `points` x `scale`, rounded half away from zero
as the Mac capture does; an entry without valid `points` and `scale`, skipped ones included, fails), and a forced appearance or locale in a scenario file (its
`//` comments aside; a `\.locale` on a line carrying `// gallery: allowed, <why>` passes: a locale forced for its
region, not its language). Four manifest flags, written by the snapshot test from the scenario, make the check honest:
`documentCanvas: true` (a card dark in both appearances by design: the pair is judged instead of each image, the
dark image's mean luminance at least 0.05 below the light one's), `imagery: true` (full-bleed imagery that does not
darken in dark: the luminance rules are waived for the pair, the byte-identical rule still applies),
`drawsNothing: true` (a screen that draws nothing by design: its blank images pass) and `skipped: "<why>"` (a card
the pass could not render honestly: no images expected, the page says why).

The partial check (`--check --only PATTERN`, `--platform P`, or both) judges only the scenarios the pattern selects (the
snapshot test's own filter: comma-separated substrings of names or slugs) on that platform, by every rule above, and only
their images; a pattern that selects nothing fails. So an --only run passes in a fresh worktree with no earlier gallery.
It prints `CHECK OK [en] (partial): <n> cards, ...`. The page is still built from the whole manifest.
"""
import argparse, glob, math, html, json, os, re, shutil, struct, subprocess, sys, time

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(REPO, os.environ.get('PREVIEW_GALLERY_OUT') or 'previews')
DATA = os.path.join(OUT, 'data')
MANIFEST = os.path.join(DATA, 'manifest.json')
DEFAULT_PLATFORM = 'iphone'
OTHER = 'other'
SCENARIO_FILES = [os.path.join(REPO, folder, name) for folder, name in (
    ('BChessGalleryTests', 'GalleryScenarios.swift'), ('BChessGalleryTests', 'GalleryFixtures.swift'),
    ('BChessMacGalleryTests', 'MacGalleryScenarios.swift'))]
LUMINANCE_THRESHOLD = 0.45
CANVAS_CONTRAST = 0.05   # documentCanvas: how much darker (mean luminance) the dark image must be than the light one
PHONE_ASPECT = 402 / 874
PASS_LABELS = {'duo': 'iPhone Duo', 'ipad': 'iPad', 'mac': 'Mac'}   # the gallery folder's name -> the device the page says


def slug(s):
    return re.sub(r'[^a-z0-9]+', '-', s.lower()).strip('-')


def load_manifest():
    if not os.path.isfile(MANIFEST):
        sys.exit(f'no {os.path.relpath(MANIFEST, REPO)}: run scripts/snapshot-gallery.sh')
    with open(MANIFEST, encoding='utf-8') as handle:
        return json.load(handle)


def platform_of(entry):
    return entry.get('platform') or DEFAULT_PLATFORM


def read_manifest(path):
    if not os.path.isfile(path):
        return []
    with open(path, encoding='utf-8') as handle:
        return json.load(handle)


def image_folders(*manifests):
    """The folders of OUT this tool owns images in: the platforms the manifests name, and other/. Never another
    directory (previews/duo is another gallery, previews/notes is somebody's); only their existing ones."""
    names = {OTHER}
    for manifest in manifests:
        names |= {platform_of(entry) for entry in manifest}
    return sorted(name for name in names if os.path.isdir(os.path.join(OUT, name)))


def image_stem(name):
    return name[:-len('.dark.png')] if name.endswith('.dark.png') else name[:-len('.png')]


def migrate():
    """Moves a flat gallery (images, manifest.json at the top) into the layout; safe to run again after a stop."""
    if not os.path.isdir(OUT):
        return
    flat_manifest = os.path.join(OUT, 'manifest.json')
    if os.path.isfile(flat_manifest):
        os.makedirs(DATA, exist_ok=True)
        os.replace(flat_manifest, MANIFEST)
    platforms = {}
    if os.path.isfile(MANIFEST):
        with open(MANIFEST, encoding='utf-8') as handle:
            platforms = {entry['slug']: platform_of(entry) for entry in json.load(handle)}
    for name in sorted(os.listdir(OUT)):
        path = os.path.join(OUT, name)
        if name.endswith('.png') and os.path.isfile(path):
            folder = platforms.get(image_stem(name), OTHER)
            os.makedirs(os.path.join(OUT, folder), exist_ok=True)
            os.replace(path, os.path.join(OUT, folder, name))


def do_import(source, partial):
    source_manifest = os.path.join(source, 'manifest.json')
    if not os.path.isfile(source_manifest):
        sys.exit(f'{source} has no manifest.json: the snapshot test did not finish')
    migrate()
    new_manifest = read_manifest(source_manifest)
    platforms = {entry['slug']: platform_of(entry) for entry in new_manifest}
    pngs = sorted(glob.glob(os.path.join(source, '*.png')))
    removed = 0
    if partial:
        # A scenario the new manifest no longer has (deleted or renamed) leaves no stray image: the light and dark PNGs
        # of every slug the old manifest listed and the new one does not, in the old entry's folder. Language folders
        # and files the old manifest never named are left alone.
        current = set(platforms)
        for entry in read_manifest(MANIFEST):
            if entry['slug'] in current:
                continue
            for tail in ('.png', '.dark.png'):
                path = os.path.join(OUT, platform_of(entry), entry['slug'] + tail)
                if os.path.isfile(path):
                    os.remove(path)
                    removed += 1
    else:
        # Only what this tool placed: the PNGs of the folders the manifests name, the manifest and the page
        for folder in image_folders(read_manifest(MANIFEST), new_manifest):
            for name in os.listdir(os.path.join(OUT, folder)):
                if name.endswith('.png'):
                    os.remove(os.path.join(OUT, folder, name))
        for stale in (MANIFEST, os.path.join(OUT, 'index.html')):
            if os.path.isfile(stale):
                os.remove(stale)
    os.makedirs(DATA, exist_ok=True)
    for png in pngs:
        folder = platforms.get(image_stem(os.path.basename(png)), OTHER)
        os.makedirs(os.path.join(OUT, folder), exist_ok=True)
        shutil.copy2(png, os.path.join(OUT, folder))
    shutil.copy2(source_manifest, MANIFEST)
    suffix = ''
    if partial:
        # What the manifest promises against what this pass delivered: the cards rendered now, and the ones kept from
        # earlier imports (not skipped on this pass, no image in this pass, an image already in the gallery)
        rendered = {image_stem(os.path.basename(png)) for png in pngs}
        fresh = {e['slug'] for e in new_manifest if e['slug'] in rendered}
        kept = sum(1 for e in new_manifest
                   if e['slug'] not in fresh and not e.get('skipped')
                   and any(os.path.isfile(os.path.join(OUT, platform_of(e), e['slug'] + tail)) for tail in ('.png', '.dark.png')))
        suffix = f': {len(fresh)} card(s) rendered, {kept} kept from earlier imports'
    print(f'imported {len(pngs)} image(s) into {os.path.relpath(OUT, REPO)}/{suffix}')
    if removed:
        print(f'removed {removed} image(s) of scenarios the manifest no longer has')


def do_import_language(source, lang):
    """A language run: the PNGs of `source` into <OUT>/<platform>/<lang>/. The gallery itself (manifest, page, English images)
    is untouched, and it need not exist yet."""
    source_manifest = os.path.join(source, 'manifest.json')
    if not os.path.isfile(source_manifest):
        sys.exit(f'{source} has no manifest.json: the snapshot test did not finish')
    platforms = {entry['slug']: platform_of(entry) for entry in read_manifest(source_manifest)}
    counts = {}
    for png in sorted(glob.glob(os.path.join(source, '*.png'))):
        folder = platforms.get(image_stem(os.path.basename(png)), OTHER)
        destination = os.path.join(OUT, folder, lang)
        os.makedirs(destination, exist_ok=True)
        shutil.copy2(png, destination)
        counts[folder] = counts.get(folder, 0) + 1
    for folder in sorted(counts):
        print(f'imported {counts[folder]} image(s) [{lang}] into {os.path.relpath(os.path.join(OUT, folder, lang), REPO)}/')


def luminances(manifest):
    """{'<folder>/<file>': (mean luminance, spread)} for every PNG of the gallery; both -1 for an undecodable one."""
    result = subprocess.run(['swift', os.path.join(REPO, 'scripts', 'preview-luminance.swift'),
                             *[os.path.join(OUT, folder) for folder in image_folders(manifest)]],
                            capture_output=True, text=True)
    values = {}
    for line in result.stdout.splitlines():
        value, spread, name = line.split(' ', 2)
        values[name] = (float(value), float(spread))
    return values, (result.stderr.strip()[:200] if result.returncode != 0 else None)


def size_ratio(entry):
    """Width / height of a scenario from the manifest's "WxH"; 0 when unreadable."""
    try:
        width, height = entry['size'].split('x')
        return int(width) / int(height)
    except (KeyError, ValueError, ZeroDivisionError):
        return 0


def round_half_away(value):
    """Swift's `.rounded()` for a positive float: exact, where floor(value + 0.5) is off for 0.49999999999999994."""
    base = math.floor(value)
    return base + 1 if value - base >= 0.5 else base


def render_size(entry):
    """The pixel size the snapshot test captured a scenario at, from the entry's `points` x `scale`, or None when either is
    missing or not a finite positive number. Rounded half away from zero (Swift's `.rounded()`), never Python's round()."""
    points, scale = entry.get('points'), entry.get('scale')

    def positive(value):
        return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value) and value > 0
    if not (isinstance(points, list) and len(points) == 2 and all(positive(n) for n in points) and positive(scale)):
        return None
    try:
        return tuple(round_half_away(n * scale) for n in points)
    except (OverflowError, ValueError):
        return None


def png_size(path):
    """(width, height) in pixels from a PNG's header; None when it is not a PNG."""
    with open(path, 'rb') as handle:
        header = handle.read(24)
    if len(header) < 24 or header[:8] != b'\x89PNG\r\n\x1a\n' or header[12:16] != b'IHDR':
        return None
    return struct.unpack('>II', header[16:24])


def percent(covered, executable):
    return f'{100 * covered / executable:.1f}%' if executable else '-'


def read_app_coverage():
    """data/coverage.json when it holds an app coverage (has `executable`); None for no file, an unreadable one or the
    old {views, notRendered} shape."""
    path = os.path.join(DATA, 'coverage.json')
    try:
        with open(path, encoding='utf-8') as handle:
            data = json.load(handle)
    except (OSError, ValueError):
        return None
    return data if isinstance(data, dict) and 'executable' in data and isinstance(data.get('files'), list) else None


def coverage_section(coverage):
    rows = ''.join(f'<tr><td>{html.escape(f["path"])}</td><td>{f["covered"]}/{f["executable"]}</td>'
                   f'<td>{percent(f["covered"], f["executable"])}</td></tr>' for f in coverage['files'])
    return (f'<section id="coverage"><h2>App coverage</h2><p class="meta">{percent(coverage["covered"], coverage["executable"])} '
            f'· {coverage["covered"]} of {coverage["executable"]} lines · measured {html.escape(str(coverage.get("measured", "")))}</p>'
            f'<table class="cov"><thead><tr><th>File</th><th>Lines</th><th>Covered</th></tr></thead><tbody>{rows}</tbody></table></section>')


def build_page(manifest):
    groups = {}
    for entry in manifest:
        groups.setdefault(entry['group'], []).append(entry)

    def slot(dest, tag, label, skipped=None):
        if skipped:
            return f'<div class="missing">not rendered on this pass: {html.escape(skipped)}</div>'
        if os.path.isfile(os.path.join(OUT, dest)):
            return f'<a href="{dest}"><img src="{dest}" alt="{html.escape(label)} · {tag}" loading="lazy"></a>'
        return '<div class="missing">missing</div>'

    def figure(entry):
        label = entry['name']
        # A landscape render is drawn as tall as a phone card, so it gets proportionally wider
        ratio = size_ratio(entry) / PHONE_ASPECT
        style = f' style="--r:{ratio:.2f}"' if ratio > 1.05 else ''
        return (f'<figure id="{entry["slug"]}"{style}><figcaption>{html.escape(label)}</figcaption><div class="pair">'
                f'<div class="shot shot-light">{slot(platform_of(entry) + "/" + entry["slug"] + ".png", "Light", label, entry.get("skipped"))}<span class="tag">Light</span></div>'
                f'<div class="shot shot-dark">{slot(platform_of(entry) + "/" + entry["slug"] + ".dark.png", "Dark", label, entry.get("skipped"))}<span class="tag">Dark</span></div>'
                f'</div></figure>')

    sections, links = [], []
    for title, entries in groups.items():
        section_id = slug(title)
        sections.append(f'<section id="{section_id}"><h2>{html.escape(title)}</h2><div class="row">'
                        f'{"".join(figure(e) for e in entries)}</div></section>')
        links.append(f'<a href="#{section_id}">{html.escape(title)}</a>')
    coverage = read_app_coverage()
    if coverage:
        sections.append(coverage_section(coverage))
        links.append('<a href="#coverage">Coverage</a>')
    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, 'index.html'), 'w', encoding='utf-8') as handle:
        handle.write(page(manifest, ''.join(sections), ''.join(links)))


def matches(entry, pattern):
    """The snapshot test's filter (galleryMatches in BChessGalleryTests/GalleryFixtures.swift): comma-separated
    substrings, trimmed and lowercased, of the name (any case) or the slug; an empty pattern matches every scenario."""
    patterns = [p.strip().lower() for p in pattern.split(',') if p.strip()]
    return not patterns or any(p in entry['name'].lower() or p in entry['slug'] for p in patterns)


def do_check(only=None, platform=None):
    """The full check (every scenario of the manifest), or with `only` and/or `platform` the partial check: only the
    scenarios that pattern and platform select are judged, by every rule, so an --only run passes in a fresh gallery."""
    migrate()
    full = load_manifest()
    build_page(full)
    partial = only is not None or platform is not None
    manifest = [e for e in full if matches(e, only or '') and (platform is None or platform_of(e) == platform)]
    selected_slugs = {e['slug'] for e in manifest}
    problems = []
    if partial and not manifest:
        what = ' '.join(filter(None, [only and f'{only}', platform and f'on platform {platform}']))
        problems.append(f'no scenario matches {what}')
    slugs = [e['slug'] for e in manifest]
    for dup in sorted({s for s in slugs if slugs.count(s) > 1}):
        problems.append(f'duplicate slug: {dup}')
    expected = {f'{platform_of(e)}/{e["slug"]}{suffix}' for e in manifest if not e.get('skipped')
                for suffix in ('.png', '.dark.png')}
    on_disk = {f'{folder}/{name}' for folder in image_folders(full)
               for name in os.listdir(os.path.join(OUT, folder)) if name.endswith('.png')}
    if partial:
        # A partial check judges only the selected scenarios' images (wherever they lie): another card's are not its own
        on_disk = {name for name in on_disk if image_stem(name.split('/', 1)[1]) in selected_slugs
                   and (platform is None or name.split('/', 1)[0] in (platform, OTHER))}
    for name in sorted(expected - on_disk):
        problems.append(f'missing: {name}')
    for name in sorted(on_disk - expected):
        problems.append(f'stray image (no scenario): {name}')
    for e in manifest:
        s = e['slug']
        render = render_size(e)
        if render is None:
            problems.append(f'no render size in the manifest (points, scale): {platform_of(e)}/{s}')
        if e.get('skipped'):
            continue
        light = os.path.join(OUT, platform_of(e), s + '.png')
        dark = os.path.join(OUT, platform_of(e), s + '.dark.png')
        if os.path.isfile(light) and os.path.isfile(dark):
            with open(light, 'rb') as a, open(dark, 'rb') as b:
                if a.read() == b.read():
                    problems.append(f'dark identical to light: {s}')
        if render is None:
            continue
        for path in (light, dark):
            size = png_size(path) if os.path.isfile(path) else None
            if size and size != render:
                problems.append(f'wrong render scale: {platform_of(e)}/{os.path.basename(path)} is {size[0]}x{size[1]} px, '
                                f'not {e["points"][0]:g}x{e["points"][1]:g} pt at {e["scale"]:g}x ({render[0]}x{render[1]})')
    luminance, error = luminances(full)
    luminance = {name: value for name, value in luminance.items() if name in on_disk}
    if error:
        problems.append('luminance helper failed: ' + error)
    flags = {f'{platform_of(e)}/{e["slug"]}': e for e in manifest}
    for name, (value, spread) in sorted(luminance.items()):
        is_dark_slot = name.endswith('.dark.png')
        entry = flags.get(image_stem(name), {})
        if value < 0:
            problems.append(f'undecodable image: {name}')
            continue
        if spread == 0 and not entry.get('drawsNothing'):
            problems.append(f'blank render (one colour everywhere): {name}')
        if entry.get('documentCanvas') or entry.get('imagery'):
            continue   # dark by design in both appearances (the pair is judged below), or imagery: no luminance rule
        if (value < LUMINANCE_THRESHOLD) != is_dark_slot:
            shown = 'dark' if value < LUMINANCE_THRESHOLD else 'light'
            problems.append(f'{shown} render in the {"dark" if is_dark_slot else "light"} slot: {name} (luminance {value:.6f})')
    for e in manifest:
        if not e.get('documentCanvas') or e.get('skipped'):
            continue
        stem = f'{platform_of(e)}/{e["slug"]}'
        light, dark = luminance.get(stem + '.png'), luminance.get(stem + '.dark.png')
        if light and dark and min(light[0], dark[0]) >= 0 and light[0] - dark[0] < CANVAS_CONTRAST:
            problems.append(f'document canvas not darker in dark: {stem} (luminance light {light[0]:.6f}, dark {dark[0]:.6f}, '
                            f'needs {CANVAS_CONTRAST} apart)')
    # The luminance check misses a forced locale, so the scenarios file is read for it (comments aside)
    for path in SCENARIO_FILES:
        if not os.path.isfile(path):
            continue
        with open(path, encoding='utf-8') as handle:
            for number, line in enumerate(handle, 1):
                code = line.split('//', 1)[0]
                allowed = '// gallery: allowed' in line   # a locale forced for its region (en_US: a 12-hour clock)
                if re.search(r'\.preferredColorScheme', code) or (re.search(r'\\\.locale', code) and not allowed):
                    problems.append(f'forced appearance or locale: {os.path.basename(path)}:{number}')
    scope = ' (partial)' if partial else ''
    if problems:
        print(f'CHECK FAILED [en]{scope} ({len(problems)}):')
        for problem in problems:
            print('  ' + problem)
        sys.exit(1)
    print(f'CHECK OK [en]{scope}: {len(manifest)} cards, light and dark complete and correctly lit')
    for e in manifest:
        if e.get('skipped'):
            print(f'{e["slug"]} skipped: {e["skipped"]}')


def do_coverage_views():
    """View types under Shared/, iOS/ and macOS/ that no scenario file names (informational, prints only)."""
    views = set()
    for folder in ('Shared', 'iOS', 'macOS'):
        for path in glob.glob(os.path.join(REPO, folder, '**', '*.swift'), recursive=True):
            with open(path, encoding='utf-8') as handle:
                views |= set(re.findall(r'^\s*(?:private |fileprivate )?struct (\w+)\s*:\s*[^{]*\bView\b', handle.read(), re.M))
    scenarios = ''
    for path in SCENARIO_FILES:
        if os.path.isfile(path):
            with open(path, encoding='utf-8') as handle:
                scenarios += handle.read()
    missing = sorted(v for v in views if not re.search(rf'\b{v}\b', scenarios))
    print(f'{len(views) - len(missing)} of {len(views)} view types appear in a scenario; not rendered:')
    for view in missing:
        print('  ' + view)


def do_coverage(xcresult):
    """The app target's coverage of a test run's result bundle into data/coverage.json, then the page."""
    def fail(message):
        print(f'coverage: {message}', file=sys.stderr)
        sys.exit(2)
    try:
        result = subprocess.run(['xcrun', 'xccov', 'view', '--report', '--json', xcresult], capture_output=True, text=True)
    except OSError as error:
        fail(f'cannot run xcrun xccov for {xcresult}: {error}')
    if result.returncode != 0:
        fail(f'xccov cannot read {xcresult}: {result.stderr.strip()[:200]}')
    try:
        targets = json.loads(result.stdout)['targets']
        target = next((t for t in targets if t.get('name') == 'BChess.app'), None)
        if target is None:
            fail(f'{xcresult} has no BChess.app target')
        files = [{'path': os.path.relpath(f['path'], REPO), 'covered': int(f['coveredLines']), 'executable': int(f['executableLines'])}
                 for f in target['files']]
        report = {'covered': int(target['coveredLines']), 'executable': int(target['executableLines'])}
    except (ValueError, KeyError, TypeError):
        fail(f'xccov printed a report for {xcresult} this script cannot read')
    # least covered first; a file with no executable lines counts as fully covered, so it goes last
    files.sort(key=lambda f: (f['covered'] / f['executable'] if f['executable'] else 1.0, f['path']))
    report['measured'] = time.strftime('%Y-%m-%d %H:%M', time.localtime(os.path.getmtime(xcresult)))
    report['files'] = files
    os.makedirs(DATA, exist_ok=True)
    with open(os.path.join(DATA, 'coverage.json'), 'w', encoding='utf-8') as handle:
        json.dump(report, handle, indent=2)
    print(f'app coverage {percent(report["covered"], report["executable"])} ({report["covered"]} of {report["executable"]} lines, '
          f'{len(files)} files) into {os.path.relpath(DATA, REPO)}/coverage.json')
    if os.path.isfile(MANIFEST):
        build_page(load_manifest())


def page(cards, sections_html, links_html):
    return f'''<!doctype html>
<html lang="en"><head>
<script>
(function(){{
  var m;
  try {{ m = localStorage.getItem('bchess-gallery-mode'); }} catch(e) {{}}
  if (m !== 'light' && m !== 'dark' && m !== 'both') {{
    m = (window.matchMedia && matchMedia('(prefers-color-scheme: dark)').matches) ? 'dark' : 'light';
  }}
  document.documentElement.setAttribute('data-mode', m);
}})();
</script>
<meta charset="utf-8"><title>BChess — screen gallery</title>
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
:root {{ --bg:#f6f4ef; --ink:#1e1d1a; --muted:#6c6a63; --card:#fff; --line:#e4e0d6; --missing-bg:#f0ede4; --accent:#7a4a24; --accent-ink:#5c3818; }}
html[data-mode="dark"] {{ --bg:#1c1b19; --ink:#eeeae2; --muted:#a39c8f; --card:#26241f; --line:#3a372f; --missing-bg:#211f1a; --accent:#c9935f; --accent-ink:#e0b283; }}
@media (prefers-color-scheme: dark) {{
  html[data-mode="both"] {{ --bg:#1c1b19; --ink:#eeeae2; --muted:#a39c8f; --card:#26241f; --line:#3a372f; --missing-bg:#211f1a; --accent:#c9935f; --accent-ink:#e0b283; }}
}}
body {{ margin:0; padding:24px 16px 48px; background:var(--bg); color:var(--ink);
  font:15px/1.4 -apple-system, "SF Pro Text", system-ui, sans-serif; }}
h1 {{ font-size:22px; margin:0 0 4px; }} p.meta {{ margin:0 0 24px; color:var(--muted); }}
h2 {{ font-size:20px; font-weight:650; margin:36px 0 16px; }}
.switch {{ display:inline-flex; gap:4px; padding:4px; margin-bottom:20px; background:var(--card); border:1px solid var(--line); border-radius:22px; }}
.switch button {{ appearance:none; border:0; background:transparent; color:var(--muted); font:inherit; font-weight:600; font-size:13px; padding:7px 16px; border-radius:18px; cursor:pointer; }}
.switch button[aria-pressed="true"] {{ background:var(--accent); color:#fff; }}
nav {{ display:flex; flex-wrap:wrap; gap:8px; margin-bottom:28px; }}
nav a {{ color:var(--ink); text-decoration:none; background:var(--card); border:1px solid var(--line); border-radius:20px; padding:7px 12px; }}
nav a:hover, nav a:focus-visible {{ border-color:var(--accent); color:var(--accent-ink); }}
section {{ scroll-margin-top:20px; }}
table.cov {{ border-collapse:collapse; background:var(--card); border:1px solid var(--line); }}
table.cov th, table.cov td {{ text-align:left; padding:6px 12px; border-bottom:1px solid var(--line); font-variant-numeric:tabular-nums; }}
table.cov th {{ color:var(--muted); font-weight:600; }}
.row {{ display:flex; flex-wrap:wrap; gap:16px; }}
figure {{ margin:0; width:calc(310px * var(--r, 1) + 10px); }}
figcaption {{ padding:0 4px 8px; font-weight:600; }}
.pair {{ display:flex; flex-wrap:wrap; gap:8px; }}
.shot {{ width:calc(150px * var(--r, 1)); }}
.shot img, .shot .missing {{ width:calc(150px * var(--r, 1)); display:block; border:1px solid var(--line); border-radius:16px; background:var(--card); box-sizing:border-box; }}
.shot .missing {{ aspect-ratio:9/19.5; display:flex; align-items:center; justify-content:center; color:var(--muted); font-size:12px; background:var(--missing-bg); }}
.shot .tag {{ display:block; text-align:center; font-size:11px; color:var(--muted); margin-top:4px; }}
html[data-mode="light"] .shot-dark, html[data-mode="dark"] .shot-light {{ display:none; }}
html[data-mode="light"] figure, html[data-mode="dark"] figure {{ width:calc(240px * var(--r, 1) + 16px); }}
html[data-mode="light"] .shot, html[data-mode="dark"] .shot {{ width:calc(240px * var(--r, 1)); }}
html[data-mode="light"] .shot img, html[data-mode="light"] .shot .missing,
html[data-mode="dark"] .shot img, html[data-mode="dark"] .shot .missing {{ width:calc(240px * var(--r, 1)); }}
</style></head><body>
<div class="switch" role="group" aria-label="Appearance">
<button type="button" data-mode-btn="light" aria-pressed="false">Light</button>
<button type="button" data-mode-btn="dark" aria-pressed="false">Dark</button>
<button type="button" data-mode-btn="both" aria-pressed="false">Both</button>
</div>
<h1>BChess — screen gallery</h1>
<p class="meta">{len(cards)} screens ({PASS_LABELS.get(os.path.basename(OUT), 'iPhone')}) · light and dark side by side.</p>
<nav aria-label="Gallery sections">{links_html}</nav>
{sections_html}
<script>
(function(){{
  var root = document.documentElement;
  var btns = document.querySelectorAll('[data-mode-btn]');
  function sync(){{
    var m = root.getAttribute('data-mode');
    for (var i = 0; i < btns.length; i++) {{
      btns[i].setAttribute('aria-pressed', btns[i].getAttribute('data-mode-btn') === m ? 'true' : 'false');
    }}
  }}
  for (var i = 0; i < btns.length; i++) {{
    btns[i].addEventListener('click', function(e){{
      var m = e.currentTarget.getAttribute('data-mode-btn');
      root.setAttribute('data-mode', m);
      try {{ localStorage.setItem('bchess-gallery-mode', m); }} catch(err) {{}}
      sync();
    }});
  }}
  sync();
}})();
</script>
</body></html>'''


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--import', dest='source', metavar='DIR', help='replace previews/ with the renders in DIR')
    parser.add_argument('--partial', action='store_true', help='with --import: keep previews/ and replace only the files in DIR')
    parser.add_argument('--lang', metavar='LANG', help='with --import: a language run (fr, de, it, he, ar): copy the PNGs into <platform>/LANG/')
    parser.add_argument('--check', action='store_true', help='rebuild the page and check; exit 1 on any problem')
    parser.add_argument('--only', metavar='PATTERN', help="with --check: the partial check, of the scenarios an --only run's pattern selects")
    parser.add_argument('--platform', metavar='P', help='with --check: the partial check, of one platform folder (iphone, duo-inner, ...)')
    parser.add_argument('--coverage-views', action='store_true', help='list the view types no scenario names')
    parser.add_argument('--coverage', metavar='XCRESULT', help="add the app coverage of a test run's result bundle to the page")
    opts = parser.parse_args()
    if opts.lang and not opts.source:
        parser.error('--lang goes with --import')
    if opts.lang and not re.fullmatch(r'[a-z]{2,3}(-[A-Za-z]{2,4})?', opts.lang):
        parser.error(f'--lang {opts.lang!r} is not a language code')
    if (opts.only is not None or opts.platform is not None) and not opts.check:
        parser.error('--only and --platform go with --check')
    if opts.lang:
        do_import_language(opts.source, opts.lang)
        return
    migrate()
    if opts.source:
        do_import(opts.source, opts.partial)
        build_page(load_manifest())
    if opts.check:
        do_check(opts.only, opts.platform)
    if opts.coverage_views:
        do_coverage_views()
    if opts.coverage:
        do_coverage(opts.coverage)
    if not (opts.source or opts.check or opts.coverage_views or opts.coverage):
        parser.print_help()


if __name__ == '__main__':
    main()
