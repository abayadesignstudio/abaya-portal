#!/usr/bin/env python3
"""Generate app/src/mobile/navy.css: the phone app's navy ("dark") theme, derived from every stylesheet.
Each light surface becomes a navy surface, dark text becomes light, navy fills become the cream accent.
Run after changing CSS:  python3 scripts/navy-theme.py   (hand-tuned rules live at the end of this script)."""
import re, pathlib
ROOT = pathlib.Path(__file__).resolve().parent.parent / 'app' / 'src'
FILES = ['styles.css', 'mobile/mobile.css', 'staff/home.css', 'staff/time-mobile.css', 'staff/fee-tri.css', 'staff/invoices.css',
         'staff/budget.css', 'staff/admin.css', 'staff/gantt.css', 'staff/agreement.css', 'staff/client-portal.css']
# every other stylesheet too (new screens are covered without editing this list); the theme itself is skipped
FILES += sorted(str(p.relative_to(ROOT)) for p in ROOT.rglob('*.css') if str(p.relative_to(ROOT)) not in FILES and p.name not in ('navy.css', 'ios-form.css'))
PAGE, SURF, SURF2, TEXT, MUTED, LINE, CREAM, NAVY = '#02253d', '#0d3553', '#164566', '#f2eee6', 'rgba(235,235,245,.62)', 'rgba(255,255,255,.14)', '#ede6d6', '#02253d'
PAGE_SEL = re.compile(r'^(html|body|\.mapp|\.mapp-cal|\.cv-phone)$')

def rgb(tok):
    tok = tok.strip().lower()
    if tok in ('#fff', 'white'): return (255, 255, 255, 1)
    if tok in ('#000', 'black'): return (0, 0, 0, 1)
    m = re.fullmatch(r'#([0-9a-f]{3}|[0-9a-f]{6})', tok)
    if m:
        h = m.group(1); h = ''.join(c * 2 for c in h) if len(h) == 3 else h
        return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), 1)
    m = re.fullmatch(r'rgba?\(([^)]*)\)', tok)
    if m:
        p = [x.strip() for x in m.group(1).split(',')]
        try: return (float(p[0]), float(p[1]), float(p[2]), float(p[3]) if len(p) > 3 else 1)
        except ValueError: return None
    return None
def lum(c): return (0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]) / 255
COLOR = re.compile(r'#[0-9a-fA-F]{6}\b|#[0-9a-fA-F]{3}\b|rgba?\([^)]*\)|\bwhite\b|\bblack\b')
def is_navy(v): return 'var(--navy)' in v or re.search(r'#02253d\b', v, re.I) is not None

def parse(css):
    """Yield (media, selector, body) for every plain rule, keeping one level of @media/@supports."""
    css = re.sub(r'/\*.*?\*/', '', css, flags=re.S)
    i, n = 0, len(css)
    def block(s, media):
        j, out = 0, []
        while j < len(s):
            k = s.find('{', j)
            if k < 0: break
            head = s[j:k].strip()
            depth, e = 1, k + 1
            while e < len(s) and depth:
                depth += {'{': 1, '}': -1}.get(s[e], 0); e += 1
            inner = s[k + 1:e - 1]
            if head.startswith('@media') or head.startswith('@supports'): out += block(inner, head)
            elif head.startswith('@'): pass  # keyframes etc.
            else: out.append((media, head, inner))
            j = e
        return out
    return block(css, None)

def scope(sel):
    out = []
    for s in sel.split(','):
        s = s.strip()
        if not s: continue
        if s.startswith('body.phone'): out.append('body.phone.navy' + s[len('body.phone'):])
        elif s in ('html', 'body', 'html,body', ':root'): out.append('body.phone.navy')
        elif s.startswith('body'): continue
        else: out.append('body.phone.navy ' + s)
    return ','.join(out)

def convert(sel, body):
    decls = [d.strip() for d in body.split(';') if ':' in d]
    props = {d.split(':', 1)[0].strip().lower(): d.split(':', 1)[1].strip() for d in decls}
    page = any(PAGE_SEL.match(s.strip()) for s in sel.split(','))
    out, bg_to_cream = [], False
    bg = props.get('background', props.get('background-color'))
    if bg and 'var(' not in bg.replace('var(--navy)', '') or (bg and is_navy(bg)):
        if 'gradient' in bg:
            nb = COLOR.sub(lambda m: (('rgba(2,37,61,%s)' % rgb(m.group())[3]) if rgb(m.group()) and lum(rgb(m.group())) > .7 else m.group()), bg)
            if nb != bg: out.append('background:' + nb)
        elif 'url(' not in bg:
            if is_navy(bg) and not page:
                out.append('background:' + CREAM); bg_to_cream = True
            else:
                m = COLOR.search(bg); c = rgb(m.group()) if m else None
                if c:
                    L = lum(c)
                    if c[3] < .5 and L < .6: out.append('background:rgba(255,255,255,%s)' % round(min(.18, c[3] * .9 + .02), 3))  # iOS gray fills
                    elif L > .9: out.append('background:' + (PAGE if page else SURF))
                    elif L > .72: out.append('background:' + (PAGE if page else SURF2))
    col = props.get('color')
    if col and 'var(' not in col.replace('var(--navy)', ''):
        if bg_to_cream: out.append('color:' + NAVY)
        elif is_navy(col): out.append('color:' + CREAM)
        else:
            m = COLOR.search(col); c = rgb(m.group()) if m else None
            if c and c[3] > .3:
                L = lum(c)
                if L < .3: out.append('color:' + TEXT)
                elif L < .62: out.append('color:' + MUTED)
            elif c and c[3] <= .3 and lum(c) < .5: out.append('color:' + MUTED)
    elif bg_to_cream and not col: out.append('color:' + NAVY)
    for p in ('border', 'border-top', 'border-bottom', 'border-left', 'border-right', 'border-color', 'outline'):
        v = props.get(p)
        if not v or 'var(' in v: continue
        nv = COLOR.sub(lambda m: (LINE if m.group().replace(' ', '').startswith('rgb(000/') or (rgb(m.group()) and lum(rgb(m.group())) > .55) else (CREAM if re.fullmatch(r'#02253d', m.group(), re.I) else m.group())), v)
        if nv != v: out.append(f'{p}:{nv}')
    return out

parts = ['/* GENERATED by scripts/navy-theme.py: navy theme for the phone app. Edit the script, not this file. */',
         'body.phone.navy{--bg:%s;--card:%s;--text:%s;--muted:%s;--line:%s;--navy:%s;color-scheme:dark;background:%s;color:%s}' % (PAGE, SURF, TEXT, MUTED, LINE, CREAM, PAGE, TEXT)]
for f in FILES:
    p = ROOT / f
    if not p.exists(): continue
    rules = []
    for media, sel, body in parse(p.read_text()):
        if 'keyframes' in sel: continue
        d = convert(sel, body); s = scope(sel)
        if d and s:
            # a source declaration marked !important would beat the theme, so its navy version is !important too
            src = {k.split(':', 1)[0].strip().lower(): k for k in body.split(';') if ':' in k}
            imp = lambda x: 'body.phone' in sel or '!important' in src.get(x.split(':', 1)[0], '') or (x.startswith('background:') and '!important' in src.get('background-color', ''))
            r = s + '{' + ';'.join(x + ' !important' if imp(x) else x for x in d) + '}'
            rules.append(f'{media}{{{r}}}' if media else r)
    parts.append(f'/* from {f} */'); parts += rules

parts.append('''/* ---- hand-tuned ---- */
body.phone.navy .mapp-head{background:#02253d !important;color:#ede6d6;box-shadow:0 1px 0 rgba(255,255,255,.08)}
body.phone.navy .mapp-pill{background:rgba(22,69,102,.92);box-shadow:0 8px 28px rgba(0,0,0,.45),inset 0 0 0 .5px rgba(255,255,255,.12)}
body.phone.navy .mapp-pill button{color:#ede6d6}
body.phone.navy .mapp-pill button.on .ic{background:#ede6d6;color:#02253d}
body.phone.navy .mapp-fab{background:#ede6d6;color:#02253d;box-shadow:0 8px 28px rgba(0,0,0,.45)}
body.phone.navy .btn{background:#ede6d6;border-color:#ede6d6;color:#02253d}
body.phone.navy .btn.secondary,body.phone.navy .btn.danger{background:rgba(255,255,255,.1);border-color:transparent;color:#f2eee6}
body.phone.navy .btn.danger{color:#ff8a80}
body.phone.navy .input,body.phone.navy select.input,body.phone.navy textarea.input{background:rgba(255,255,255,.08) !important;color:#f2eee6}
body.phone.navy .input:focus{box-shadow:0 0 0 2px #ede6d6}
body.phone.navy .input::placeholder,body.phone.navy .qp-title::placeholder{color:rgba(235,235,245,.38)}
body.phone.navy select.input{background-image:url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='12' height='8' viewBox='0 0 12 8'%3E%3Cpath d='M1 1.5l5 5 5-5' fill='none' stroke='%23ede6d6' stroke-width='1.8' stroke-linecap='round' stroke-linejoin='round'/%3E%3C/svg%3E") !important;background-repeat:no-repeat !important;background-position:right 14px center !important}
body.phone.navy input[type=checkbox]:not(.qp-chip input){background:rgba(255,255,255,.16)}
body.phone.navy input[type=checkbox]:not(.qp-chip input):checked{background:#34c759}
body.phone.navy .qp-tabs{background:rgba(255,255,255,.1) !important}
body.phone.navy .qp-tab{color:#f2eee6 !important}
body.phone.navy .qp-tab.on{background:#ede6d6 !important;color:#02253d !important}
body.phone.navy .qp-chip{background:rgba(255,255,255,.1) !important;color:#f2eee6}
body.phone.navy .qp-chip.on{background:#ede6d6 !important;color:#02253d !important}
body.phone.navy .qp,body.phone.navy .mapp-menu,body.phone.navy .loc-list{background:#164566;box-shadow:0 18px 50px rgba(0,0,0,.5)}
body.phone.navy .mapp-sheet{background:#02253d}
body.phone.navy .err{background:rgba(180,35,24,.22);border-color:rgba(255,138,128,.35);color:#ffb4ab}
body.phone.navy .ok{color:#7ee2a8}
body.phone.navy a{color:#ede6d6}
body.phone.navy .table th{color:rgba(235,235,245,.62)}
body.phone.navy .table td,body.phone.navy .table th{border-color:rgba(255,255,255,.1)}
body.phone.navy .fc-avg,body.phone.navy .fc-sf-foot b{color:#ede6d6}
body.phone.navy .fc-dot{background:#0d3553;border-color:#ede6d6;color:#ede6d6}
body.phone.navy .fc-n{border-color:#ede6d6;color:#ede6d6}
body.phone.navy .fc-n.on{background:#ede6d6;color:#02253d}
body.phone.navy .fc-avgtick{background:#ede6d6}
body.phone.navy .fc-track{background:rgba(255,255,255,.2)}
body.phone.navy .loc-map{background:rgba(255,255,255,.1);color:#ede6d6}
body.phone.navy .loc-list li.on,body.phone.navy .loc-list li:hover{background:rgba(255,255,255,.08)}
body.phone.navy img{color-scheme:light}
body.phone.navy .qp-title{background:transparent !important;color:#f2eee6 !important}
body.phone.navy .qp-tab:not(.on){background:transparent !important}
body.phone.navy .m-card{border:0 !important}
body.phone.navy .mapp-menu button+button{border-top:0 !important}
body.phone.navy .mapp-menu button+button::before,body.phone.navy .fc-row+.fc-row::before{background:rgba(255,255,255,.14) !important}
body.phone.navy .m-card.tinted{background:var(--pc) !important;color:#fff !important}
body.phone.navy .m-card.tinted .m-chip{background:#fff !important;color:var(--pc) !important}
body.phone.navy .m-card.tinted .m-sub{color:rgba(255,255,255,.8) !important}
body.phone.navy .m-card.tinted .m-play{background:#fff !important;color:var(--pc) !important}
body.phone.navy .m-card.tinted .m-play.stop{background:#34c759 !important;color:#fff !important}
body.phone.navy .m-card.tinted .m-edit{color:#fff !important}
body.phone.navy .cbx-list{background:#164566 !important;border-color:rgba(255,255,255,.14) !important;box-shadow:0 18px 50px rgba(0,0,0,.5) !important}
body.phone.navy .cbx-opt{color:#f2eee6 !important}
body.phone.navy .cbx-opt.is-active{background:rgba(255,255,255,.1) !important}
body.phone.navy .cbx-empty,body.phone.navy .cbx-group{color:rgba(235,235,245,.62) !important}
body.phone.navy .cvp-seg button[aria-pressed="true"]{background:#2a5d82 !important;box-shadow:0 2px 6px rgba(0,0,0,.35) !important}
body.phone.navy .ask-intro,body.phone.navy .ask-intro p{color:rgba(235,235,245,.72) !important}
body.phone.navy .ask-bar textarea::placeholder,body.phone.navy input::placeholder,body.phone.navy textarea::placeholder{color:rgba(235,235,245,.45) !important}
body.phone.navy .ask-bar textarea{color:#f2eee6 !important}
body.phone.navy .mapp-pill .mapp-fab .ic{background:#ede6d6 !important;color:#02253d !important}
body.phone.navy [style*="background: rgb(255, 255, 255)"],body.phone.navy [style*="background: white"],body.phone.navy [style*="background: rgb(246, 245, 242)"],body.phone.navy [style*="background: rgb(246, 248, 251)"],body.phone.navy [style*="background-color: rgb(255, 255, 255)"]{background:#0d3553 !important;color:#f2eee6 !important}
body.phone.navy [style*="color: rgb(2, 37, 61)"]:not(.tag){color:#ede6d6 !important}''')
(ROOT / 'mobile' / 'navy.css').write_text('\n'.join(parts) + '\n')
print('rules:', sum(1 for x in parts if '{' in x))
