#!/usr/bin/env python3
"""말끔 앱 아이콘 시안 3종의 SVG를 만든다. 맥 아이콘 격자: 1024 안에 824 둥근 사각형."""
import os
HERE = os.path.dirname(os.path.abspath(__file__))

def star(cx, cy, r, fill):
    k = r * 0.16
    return (f'<path d="M{cx} {cy-r}C{cx+k} {cy-k} {cx+k} {cy-k} {cx+r} {cy}C{cx+k} {cy+k} {cx+k} {cy+k} {cx} {cy+r}'
            f'C{cx-k} {cy+k} {cx-k} {cy+k} {cx-r} {cy}C{cx-k} {cy-k} {cx-k} {cy-k} {cx} {cy-r}Z" fill="{fill}"/>')

def plate(fill): return f'<rect x="100" y="100" width="824" height="824" rx="186" fill="{fill}"/>'
def body(fill): return f'<path d="M322 452H702L672 758A52 52 0 0 1 620 804H404A52 52 0 0 1 352 758Z" fill="{fill}" stroke="{fill}" stroke-width="24" stroke-linejoin="round"/>'
def lid(fill, turn=""):
    return (f'<g{turn}><path d="M444 356V330A34 34 0 0 1 478 296H546A34 34 0 0 1 580 330V356" fill="none" stroke="{fill}" stroke-width="36"/>'
            f'<rect x="282" y="348" width="460" height="64" rx="32" fill="{fill}"/></g>')

def a():
    art = body("#5FD3B6") + lid("#5FD3B6", ' transform="rotate(-13 282 412)"') + star(512, 628, 140, "#0E3B31") + star(312, 262, 54, "#FFFFFF")
    return plate("#0E3B31") + f'<g transform="translate(0 -14)">{art}</g>'

def b():
    dots = ""
    for col, (x, size) in enumerate([(586, 62), (668, 46), (742, 30)]):
        for row in range(4 - (col == 2)):
            y = 459 + row * 82 + (41 if col == 2 else 0)
            dots += f'<rect x="{x-size/2}" y="{y-size/2}" width="{size}" height="{size}" rx="{size*0.22:.0f}" fill="#0E3B31"/>'
    folder = '<path d="M236 344A44 44 0 0 1 280 300H420L476 356H530V736H280A44 44 0 0 1 236 692Z" fill="#0E3B31"/>'
    return plate("#5FD3B6") + folder + dots

def c():
    check = '<path d="M430 628L494 692L604 560" fill="none" stroke="#FFFFFF" stroke-width="56" stroke-linecap="round" stroke-linejoin="round"/>'
    return plate("#EEF6F3") + f'<g transform="translate(0 -34)">{body("#0B7A61") + lid("#0B7A61") + check}</g>'

ICONS = {"A": a, "B": b, "C": c}
def svg(k, size=1024): return f'<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="0 0 1024 1024">{ICONS[k]()}</svg>'

if __name__ == "__main__":
    for k in ICONS:
        open(f"{HERE}/icon_{k}.svg", "w").write(svg(k))
