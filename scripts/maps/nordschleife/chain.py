# Chain the Nordschleife ways (OSM) into one clockwise loop from a start node; write loop.json.
import xml.etree.ElementTree as ET, math, json, sys
src, out = sys.argv[1], sys.argv[2]
r = ET.parse(src).getroot()
nodes = {n.get('id'): (float(n.get('lat')), float(n.get('lon'))) for n in r.iter('node')}
ways = {}
for w in r.iter('way'):
    t = {x.get('k'): x.get('v') for x in w.iter('tag')}
    ways[w.get('id')] = (t.get('name') or '', [x.get('ref') for x in w.iter('nd')])
avoid = ('Boxengasse', 'Anbindung', 'Sprint', 'Müllenbach', 'Variante', 'Rallycross', 'GP')
seq = list(ways['1009142894'][1]); order = ['1009142894']   # Sabine-Schmitz-Kurve
while True:
    end = seq[-1]
    c = [k for k, v in ways.items() if v[1][0] == end and k not in order and not any(a in v[0] for a in avoid)]
    if not c:
        print('stuck', end, [ways[o][0] for o in order][-3:]); sys.exit(1)
    if len(c) > 1: print('choice', [(k, ways[k][0]) for k in c])
    k = c[0]; order.append(k); seq += ways[k][1][1:]
    if seq[-1] == seq[0]: break
print(' > '.join(ways[o][0] or '·' for o in order))
lat0 = nodes[seq[0]][0]
kx = 111320 * math.cos(math.radians(lat0))
def xy(n): la, lo = nodes[n]; return (lo * kx, la * 110540)
pts = [xy(n) for n in seq]
L = sum(math.dist(a, b) for a, b in zip(pts, pts[1:]))
area = sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(pts, pts[1:])) / 2
print('nodes', len(seq), 'length', round(L), 'signed area', round(area))
for nid in ['370477491', '3099078401']:
    p = xy(nid); best = min(range(len(pts)), key=lambda i: math.dist(p, pts[i]))
    print(nid, 'nearest loop node', best, seq[best], round(math.dist(p, pts[best]), 1))
json.dump({'ids': seq, 'latlon': [nodes[n] for n in seq], 'order': [ways[o][0] for o in order]}, open(out, 'w'))
