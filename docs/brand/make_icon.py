"""Generates the Poltergeist mark: a pointer arrow whose trailing edge is a ghost's hem."""
import math, sys

def mark(tx=0.0, ty=0.0, s=1.0):
    tip = (300, 190)          # pointer tip, top left
    bottom = (300, 800)       # end of the straight left edge
    corner = (760, 650)       # end of the diagonal edge
    # scalloped hem from corner back to bottom
    n = 4
    dx, dy = bottom[0] - corner[0], bottom[1] - corner[1]
    length = math.hypot(dx, dy)
    nx, ny = -dy / length, dx / length      # points away from the body
    if ny < 0:
        nx, ny = -nx, -ny
    d = f"M {tip[0]} {tip[1]} L {corner[0]} {corner[1]} "
    for i in range(n):
        t1 = (i + 1) / n
        tm = (i + 0.5) / n
        ex, ey = corner[0] + dx * t1, corner[1] + dy * t1
        mx, my = corner[0] + dx * tm, corner[1] + dy * tm
        amp = 92
        d += f"Q {mx + nx * amp:.1f} {my + ny * amp:.1f} {ex:.1f} {ey:.1f} "
    d += "Z"
    return f'''<g transform="translate({tx} {ty}) scale({s})">
    <path d="{d}" fill="url(#body)" stroke="url(#body)" stroke-width="56" stroke-linejoin="round"/>
    <ellipse cx="392" cy="470" rx="34" ry="46" fill="#0B1322"/>
    <ellipse cx="502" cy="548" rx="34" ry="46" fill="#0B1322"/>
  </g>'''

DEFS = '''<defs>
    <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#16233B"/><stop offset="1" stop-color="#070B14"/>
    </linearGradient>
    <radialGradient id="glow" cx="0.46" cy="0.5" r="0.5">
      <stop offset="0" stop-color="#73EBCC" stop-opacity="0.30"/><stop offset="1" stop-color="#73EBCC" stop-opacity="0"/>
    </radialGradient>
    <linearGradient id="body" x1="0.2" y1="0" x2="0.7" y2="1">
      <stop offset="0" stop-color="#E9FFF8"/><stop offset="0.55" stop-color="#73EBCC"/><stop offset="1" stop-color="#1A9E8B"/>
    </linearGradient>
  </defs>'''

icon = f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
  {DEFS}
  <rect width="1024" height="1024" fill="url(#bg)"/>
  <circle cx="480" cy="520" r="470" fill="url(#glow)"/>
  {mark(tx=10, ty=14)}
</svg>'''
open("icon.svg", "w").write(icon)

logo = f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1180 300" width="1180" height="300">
  {DEFS}
  <rect width="1180" height="300" rx="36" fill="url(#bg)"/>
  {mark(tx=10, ty=4, s=0.29)}
  <text x="300" y="186" font-family="-apple-system, 'SF Pro Display', 'Helvetica Neue', Helvetica, Arial, sans-serif"
        font-size="124" font-weight="700" letter-spacing="-3" fill="#E9FFF8">Poltergeist</text>
</svg>'''
open("logo.svg", "w").write(logo)
