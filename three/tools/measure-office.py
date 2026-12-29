"""python tools/measure-office.py OFFICE.html NEW_OUTPUT_DIR

Requires installed Chrome and the Python playwright package. Use the standalone
HTML from build-office.mjs so the measurements and screenshots share one build.
"""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import re
from statistics import mean, median
import struct

from playwright.sync_api import sync_playwright


MODES = ['member', 'local', 'coarse', 'fine', 'detail', 'grid']
SIZE = (1600, 900)
URL = 'http://127.0.0.1/office.html?bench=1'

# Three's ImageLoader uses detached <img> elements. Their decode failures
# don't reach the page's error listener, even when the loading manager ends.
WATCH_IMAGES = """() => {
    const create = document.createElementNS
    document.createElementNS = function(...args) {
        const node = create.apply(this, args)
        if (node instanceof HTMLImageElement) {
            node.addEventListener('error', () => console.error('Texture failed: ' + node.src.slice(0, 80)))
        }
        return node
    }
}"""

PREPARE = """modes => {
    const lab = window.officeLab
    const canvas = document.querySelector('body > canvas')
    const gl = canvas.getContext('webgl2')
    if (!crossOriginIsolated || !document.body.classList.contains('test'))
        throw Error('Expected the isolated bench=1 viewer')
    for (const mode of modes) {
        if (!document.querySelector('[data-mode="' + mode + '"]'))
            throw Error('Viewer does not contain mode ' + mode)
    }
    document.getElementById('wipe').checked = false
    window.checkGL = () => {
        const error = gl.getError()
        if (gl.isContextLost() || error) throw Error('WebGL error: ' + error)
    }
    lab.sync()
    checkGL()
    return {gpu:lab.gpu, size:[gl.drawingBufferWidth, gl.drawingBufferHeight],
            antialias:gl.getContextAttributes().antialias}
}"""

# Single synchronous JS loop. Initial uploads, shader compilation, Python IPC
# and PNG encoding are outside the timed intervals. Drain once per batch.
RENDER = """({mode, view, warm, runs, frames}) => {
    const lab = window.officeLab, out = []
    lab.setup(mode, 3)
    lab.view(view)
    for (let i = 0; i < warm; ++i) lab.render()
    lab.sync()
    checkGL()
    for (let run = 0; run < runs; ++run) {
        let info
        const start = performance.now()
        for (let i = 0; i < frames; ++i) info = lab.render()
        lab.sync()
        const elapsed_ms = performance.now() - start
        checkGL()
        out.push({elapsed_ms, mean_ms:elapsed_ms / frames, ...info})
    }
    return out
}"""

SPREAD = """mode => {
    const lab = window.officeLab, edits = []
    lab.setup(mode, 0)
    for (const dy of [0,10.8,21.6,32.4])
        for(let i=0; i<3; i++) edits.push(lab.shot(i,dy))
    lab.view('full')
    const draws=lab.render()
    lab.sync()
    checkGL()
    return {edits, ...lab.report(), ...draws}
}"""

CAPTURE = """view => {
    const lab = window.officeLab
    lab.view(view)
    lab.render()
    const data = document.querySelector('body > canvas').toDataURL('image/png')
    checkGL()
    return data.split(',')[1]
}"""


def summarize(cpu, render):
    hits = [[e['totalMs'] for e in run['edits']] for run in cpu]
    reports = [{k: v for k, v in r.items() if k not in ('init', 'edits')} for r in cpu]
    if any(len(row) != 3 for row in hits) or any(report != reports[0] for report in reports):
        raise ValueError('Expected three strikes with consistent geometry in every round')
    draw_counts = {(r['calls'], r['triangles']) for r in render}
    if len(draw_counts) != 1 or min(next(iter(draw_counts))) <= 0:
        raise ValueError(f'Invalid or unstable draw counts: {draw_counts}')
    return {
        'init_median_ms': median(r['init'] for r in cpu),
        'first_median_ms': median(row[0] for row in hits),
        'first_max_ms': max(row[0] for row in hits),
        'three_median_ms': median(sum(row) for row in hits),
        'worst_hit_ms': max(max(row) for row in hits),
        'render_mean_ms': mean(r['mean_ms'] for r in render),
        'render_median_ms': median(r['mean_ms'] for r in render),
        'calls': render[0]['calls'], 'triangles': render[0]['triangles'], 'report': reports[0],
    }


def measure(html, output, modes=MODES, cpu_warm=2, cpu_rounds=7, warm=60, runs=3, frames=120):
    if output.exists():
        raise FileExistsError(f'Choose a new output directory: {output}')
    data = html.read_bytes()
    settings = dict(modes=modes, cpu_warm=cpu_warm, cpu_rounds=cpu_rounds, render_views=['close','full'],
                    render_warm=warm, render_runs=runs, frames_per_run=frames, sync='1px read per run')
    raw = {mode: {'cpu': [], 'render': [], 'spread': []} for mode in modes}
    errors = []

    def check_errors():
        if errors:
            raise RuntimeError('\n'.join(errors))

    with sync_playwright() as p:
        browser = p.chromium.launch(channel='chrome', headless=True, args=[
            '--enable-gpu', '--use-angle=d3d11', '--disable-frame-rate-limit', '--disable-gpu-vsync',
            '--disable-background-timer-throttling', '--disable-renderer-backgrounding',
        ])
        page = browser.new_page(viewport=dict(width=SIZE[0], height=SIZE[1]), device_scale_factor=1)
        page.on('pageerror', lambda err: errors.append(str(err)[:500]))
        page.on('console', lambda msg: errors.append(msg.text[:500]) if msg.type == 'error' else None)
        page.on('requestfailed', lambda req: errors.append(f'{req.failure}: {req.url[:120]}'))
        page.add_init_script('(' + WATCH_IMAGES + ')()')

        # Intercept the entire standalone page in memory. COOP/COEP retains
        # sub-millisecond timing precision for the fastest individual edits.
        page.route('**/*', lambda route: route.fulfill(
            body=data, content_type='text/html; charset=utf-8',
            headers={'Cross-Origin-Opener-Policy': 'same-origin',
                     'Cross-Origin-Embedder-Policy': 'require-corp'}
        ) if route.request.url == URL else route.abort())
        page.goto(URL)
        try:
            page.wait_for_function('() => !!window.officeLab')
        finally:
            check_errors()
        result = page.evaluate(PREPARE, modes)
        gpu = result['gpu']
        if 'D3D11' not in gpu or re.search('swiftshader|llvmpipe|basic render|software|warp', gpu, re.I):
            raise RuntimeError(f'Hardware D3D11 renderer required: {gpu}')
        if tuple(result['size']) != SIZE:
            raise RuntimeError(f'Unexpected viewport: {result["size"]}')
        print('Chrome', browser.version, gpu, flush=True)
        result.update(chrome=browser.version, html_sha256=hashlib.sha256(data).hexdigest(),
                      settings=settings, raw=raw, summary={})

        # Change the starting mode every round. setup() only constructs
        # and edits the model. No rendering or readback during CPU sampling.
        for i in range(-cpu_warm, cpu_rounds):
            offset = i % len(modes)
            for mode in modes[offset:] + modes[:offset]:
                sample = page.evaluate('m => officeLab.setup(m, 3)', mode)
                check_errors()
                if i >= 0:
                    raw[mode]['cpu'].append(sample)
        for view in settings['render_views']:
            for mode in modes if view == 'close' else reversed(modes):
                samples = page.evaluate(RENDER, dict(mode=mode, view=view, warm=warm, runs=runs, frames=frames))
                check_errors()
                raw[mode]['render' if view == 'close' else 'full'] = samples
                summary = summarize(raw[mode]['cpu'], samples)
                if view == 'close':
                    result['summary'][mode] = summary
                else:
                    result['summary'][mode]['full'] = {k: summary[k] for k in
                        ('render_mean_ms', 'render_median_ms', 'calls', 'triangles')}

        # Four vertically separated openings. The edits include CPU meshing
        # and batching only, as above. Render once after all twelve edits.
        settings['spread_offsets_m'] = [0, 10.8, 21.6, 32.4]
        for i in range(3):
            for mode in modes[i:] + modes[:i]:
                spread = page.evaluate(SPREAD, mode)
                check_errors()
                raw[mode]['spread'].append(spread)
        for mode in modes:
            spread = raw[mode]['spread']
            costs = [[e['totalMs'] for e in run['edits']] for run in spread]
            if any(len(row) != 12 for row in costs):
                raise ValueError('Missing edits in the multi-floor test')
            result['summary'][mode]['spread'] = {
                'total_median_ms': median(sum(row) for row in costs),
                'worst_hit_ms': max(max(row) for row in costs),
                **{k:v for k,v in spread[-1].items() if k != 'edits'},
            }
        output.mkdir()
        for mode in modes:
            page.evaluate('m => officeLab.setup(m, 3)', mode)
            for view in ('close', 'angle', 'full'):
                png = base64.b64decode(page.evaluate(CAPTURE, view), validate=True)
                check_errors()
                if not png.startswith(b'\x89PNG\r\n\x1a\n') or struct.unpack_from('>II', png, 16) != SIZE:
                    raise ValueError(f'Invalid screenshot: {mode}-{view}')
                (output / f'{mode}-{view}.png').write_bytes(png)
        browser.close()
        check_errors()
    (output / 'metrics.json').write_text(json.dumps(result, indent=2, allow_nan=False), encoding='utf8')
    print(json.dumps(result['summary'], indent=2))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('html', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    measure(args.html, args.output)
