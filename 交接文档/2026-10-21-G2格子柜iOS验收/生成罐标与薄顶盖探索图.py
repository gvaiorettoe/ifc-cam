from pathlib import Path
from html import escape
import re

OUT = Path('交接文档/2026-10-21-G2格子柜iOS验收')
OUT.mkdir(parents=True, exist_ok=True)
FONT = "'Noto Sans CJK TC','PingFang TC','Arial',sans-serif"

def text(x, y, s, size, color, weight=500, anchor='start', extra=''):
    return f'<text x="{x}" y="{y}" fill="{color}" font-family="{FONT}" font-size="{size}" font-weight="{weight}" text-anchor="{anchor}" {extra}>{escape(s)}</text>'

def vertical(x, y, s, size, color, spacing=24):
    return ''.join(text(x, y+i*spacing, ch, size, color, 800, 'middle') for i,ch in enumerate(s))

films = [
    ('01','舊時光','200','WARM NEGATIVE','tan'),
    ('02','銀幕','250','MIDNIGHT COLOR','blue'),
    ('03','清風','400','GREEN NEGATIVE','green'),
    ('04','黑白','400','MONOCHROME','mono'),
    ('05','日光','100','DAYLIGHT COLOR','day'),
    ('06','黃昏','400','GOLDEN HOUR','yellow'),
]

def label(ix, lx, ly, lw, lh, name, iso, kind):
    a=[]
    if kind=='tan':
        a += [f'<rect x="{lx}" y="{ly}" width="{lw}" height="{lh}" fill="#BE9A69"/>',
              f'<rect x="{lx}" y="{ly}" width="{lw}" height="51" fill="#E9DFCA"/>',
              f'<rect x="{lx}" y="{ly+51}" width="{lw}" height="5" fill="#B45F3B"/>',
              f'<rect x="{lx}" y="{ly+138}" width="{lw}" height="21" fill="#8D643E"/>',
              text(lx+lw/2,ly+39,iso,38,'#4D382B',800,'middle'),
              vertical(lx+lw/2,ly+77,name,19,'#30251B',25)]
    elif kind=='blue':
        a += [f'<rect x="{lx}" y="{ly}" width="{lw}" height="{lh}" fill="#183D69"/>',
              f'<rect x="{lx}" y="{ly}" width="22" height="{lh}" fill="#69A8AE"/>',
              f'<rect x="{lx+67}" y="{ly}" width="29" height="{lh}" fill="#2B6594"/>',
              f'<rect x="{lx}" y="{ly+139}" width="{lw}" height="20" fill="#C39C56"/>',
              vertical(lx+60,ly+42,name,25,'#F3EEDF',31),
              text(lx+lw/2,ly+130,iso,29,'#F5F0E4',800,'middle')]
    elif kind=='green':
        a += [f'<rect x="{lx}" y="{ly}" width="{lw}" height="{lh}" fill="#166546"/>',
              f'<rect x="{lx}" y="{ly}" width="43" height="{lh}" fill="#E2E8D8"/>',
              f'<rect x="{lx+41}" y="{ly}" width="4" height="{lh}" fill="#A45C51"/>',
              f'<rect x="{lx}" y="{ly+133}" width="{lw}" height="26" fill="#0E4E37"/>',
              vertical(lx+70,ly+40,name,23,'#F6F1E2',27),
              vertical(lx+21,ly+73,iso,22,'#214532',25)]
    elif kind=='mono':
        a += [f'<rect x="{lx}" y="{ly}" width="{lw}" height="{lh}" fill="#161A19"/>',
              f'<rect x="{lx}" y="{ly}" width="{lw}" height="43" fill="#E9E7DD"/>',
              f'<rect x="{lx+7}" y="{ly+62}" width="3" height="63" fill="#E7E7E1"/>',
              vertical(lx+lw/2,ly+78,name,25,'#F3F2E9',32),
              text(lx+lw/2,ly+139,iso,28,'#EAE7DF',800,'middle')]
    elif kind=='day':
        a += [f'<rect x="{lx}" y="{ly}" width="{lw}" height="{lh}" fill="#1A734B"/>',
              f'<rect x="{lx}" y="{ly}" width="{lw}" height="56" fill="#E6EDE0"/>',
              f'<rect x="{lx}" y="{ly+119}" width="{lw}" height="14" fill="#5BA775"/>',
              text(lx+lw/2,ly+43,iso,38,'#244A35',800,'middle'),
              vertical(lx+lw/2,ly+85,name,24,'#F6F6EA',31)]
    else:
        a += [f'<rect x="{lx}" y="{ly}" width="{lw}" height="{lh}" fill="#E2AE2D"/>',
              f'<rect x="{lx}" y="{ly+75}" width="{lw}" height="30" fill="#F2CE70"/>',
              f'<rect x="{lx}" y="{ly+133}" width="{lw}" height="26" fill="#24523A"/>',
              vertical(lx+lw/2,ly+39,name,23,'#263429',29),
              text(lx+lw/2,ly+132,iso,28,'#183D2B',800,'middle')]
    a += [text(lx+lw/2,ly+154,'IFC / 35MM',8,'#F7F3E8',700,'middle')]
    return '\n'.join(a)

def cubby(ix, x, y, item, show_tag=True):
    num,name,iso,subtitle,kind=item
    bx=x+20; by=y+30; lx=bx+5; ly=by+30
    p=[]
    p += [f'<g id="film-{ix}">',
          f'<rect x="{x}" y="{y}" width="146" height="298" rx="5" fill="#D2B790"/>',
          f'<rect x="{x+10}" y="{y+10}" width="126" height="244" fill="url(#cubbyBack)"/>',
          f'<path d="M{x+10} {y+10}h9v244h-9z" fill="#A68C6D" opacity=".7"/>',
          f'<path d="M{x+10} {y+10}h126v10H{x+10}z" fill="#A78F70" opacity=".38"/>',
          f'<path d="M{x+127} {y+10}h9v244h-9z" fill="#E1CEAC" opacity=".8"/>',
          f'<ellipse cx="{bx+53}" cy="{by+203}" rx="59" ry="8" fill="#493D2E" opacity=".24"/>',
          f'<rect x="{bx+2}" y="{by+19}" width="102" height="178" rx="5" fill="url(#metalBody)"/>',
          f'<g clip-path="url(#paperClip{ix})"><g transform="translate(0 {ly}) scale(1 .887) translate(0 {-ly})">{label(ix,lx,ly,96,159,name,iso,kind)}</g></g>',
          f'<path d="M{lx} {ly}h9v141h-9z" fill="#171713" opacity=".14"/>',
          f'<path d="M{lx+89} {ly}h7v141h-7z" fill="#171713" opacity=".19"/>',
          f'<path d="M{bx} {by+192}q53 8 106 0v7q-53 10-106 0z" fill="url(#capFront)"/>',
          f'<ellipse cx="{bx+53}" cy="{by+195}" rx="53" ry="7" fill="url(#capTop)"/>',
          f'<ellipse cx="{bx+53}" cy="{by+14}" rx="53" ry="5" fill="url(#capTop)"/>',
          f'<path d="M{bx} {by+14}q53 7 106 0v5q-53 8-106 0z" fill="url(#capFront)"/>',
          f'<rect x="{bx+42}" y="{by+3}" width="22" height="10" rx="2" fill="url(#spoolSide)"/>',
          f'<ellipse cx="{bx+53}" cy="{by+3}" rx="11" ry="3" fill="url(#spoolTop)"/>',
          f'<rect x="{x}" y="{y+254}" width="146" height="44" fill="url(#rail)"/>',
          f'<path d="M{x} {y+254}h146v6H{x}z" fill="#F0D8B4"/>',
          text(x+73,y+276,f'{name}  {iso}',15,'#34291C',750,'middle'),
          text(x+73,y+292,subtitle,9,'#715C43',500,'middle')]
    if show_tag:
        p.append(text(x,y-12,f'方案 {num}',13,'#806A4C',700))
    p.append('</g>')
    return '\n'.join(p)

parts=[f'''<svg xmlns="http://www.w3.org/2000/svg" width="1440" height="980" viewBox="0 0 1440 980">
<defs>
 <linearGradient id="cubbyBack" x2="0" y2="1"><stop stop-color="#CDBB9E"/><stop offset=".24" stop-color="#F5EBD8"/><stop offset="1" stop-color="#E3D1AF"/></linearGradient>
 <linearGradient id="rail" x2="0" y2="1"><stop stop-color="#E7C99D"/><stop offset="1" stop-color="#C4A174"/></linearGradient>
 <linearGradient id="metalBody"><stop stop-color="#171C1D"/><stop offset=".2" stop-color="#303637"/><stop offset=".52" stop-color="#383E3F"/><stop offset=".8" stop-color="#272D2E"/><stop offset="1" stop-color="#111516"/></linearGradient>
 <linearGradient id="capTop"><stop stop-color="#141819"/><stop offset=".48" stop-color="#525859"/><stop offset="1" stop-color="#15191A"/></linearGradient>
 <linearGradient id="capFront"><stop stop-color="#121617"/><stop offset=".5" stop-color="#313738"/><stop offset="1" stop-color="#0F1314"/></linearGradient>
 <linearGradient id="spoolSide"><stop stop-color="#15191A"/><stop offset=".45" stop-color="#424748"/><stop offset="1" stop-color="#131718"/></linearGradient>
 <linearGradient id="spoolTop"><stop stop-color="#34393A"/><stop offset=".5" stop-color="#606667"/><stop offset="1" stop-color="#252A2B"/></linearGradient>
 {''.join(f'<clipPath id="paperClip{i}"><rect x="{x+25}" y="{y+60}" width="96" height="141" rx="2"/></clipPath>' for i,(x,y) in enumerate([(70,158),(320,158),(570,158),(70,532),(320,532),(570,532)]))}
</defs>
<rect width="1440" height="980" fill="#F8F3EA"/>
<path d="M50 111H1390" stroke="#CBB99E" stroke-width="1"/>
{text(70,61,'IFC Cam  /  G2 胶卷暗盒视觉探索',32,'#241E18',800)}
{text(70,91,'六种卷标语言 · 同一真实圆柱结构 · 薄型三维顶盖',16,'#806F5C')}
''']
for i, (item, x, y) in enumerate(zip(films,[70,320,570,70,320,570],[158,158,158,532,532,532])):
    parts.append(cubby(i,x,y,item))
parts += [
    '<g transform="translate(-90 0)">',
    '<rect x="905" y="143" width="475" height="698" rx="13" fill="#F0E7D9" stroke="#DAC9B0"/>',
    text(938,189,'顶盖：从厚横杠到薄圆盖',25,'#30251B',800),
    text(938,220,'参考图的轴芯被肩部包住，盖沿有前后体积。',15,'#6C5A47'),
    '<rect x="938" y="254" width="409" height="228" rx="8" fill="#E6D4B6"/>',
    '<ellipse cx="1142" cy="442" rx="101" ry="12" fill="#45392A" opacity=".24"/>',
    '<rect x="1040" y="326" width="204" height="119" rx="7" fill="url(#metalBody)"/>',
    '<rect x="1046" y="342" width="192" height="99" rx="2" fill="#2F7154"/>',
    '<path d="M1040 332q102 9 204 0v5q-102 12-204 0z" fill="url(#capFront)"/>',
    '<ellipse cx="1142" cy="332" rx="102" ry="6" fill="url(#capTop)"/>',
    '<rect x="1121" y="310" width="42" height="20" rx="3" fill="url(#spoolSide)"/>',
    '<ellipse cx="1142" cy="310" rx="21" ry="5" fill="url(#spoolTop)"/>',
    '<path d="M1221 296l49-31" stroke="#8D785C" stroke-width="1.5"/>',
    text(1272,263,'椭圆顶面',13,'#604F3C',600),
    '<path d="M1229 334l45 19" stroke="#8D785C" stroke-width="1.5"/>',
    text(1277,367,'薄肩 / 前沿',13,'#604F3C',600),
    '<path d="M940 522h409" stroke="#CDBB9F"/>',
    text(938,562,'设计原则',21,'#30251B',750),
    text(938,601,'01  罐体约 1.9 : 1，格内四周留白均衡。',16,'#574735'),
    text(938,641,'02  罐身只用柔和侧向明暗，不画白色硬高光。',16,'#574735'),
    text(938,681,'03  卷标只用横向、竖向分区和数字建立区别。',16,'#574735'),
    text(938,721,'04  卷名和拍摄数仍放在加厚层板正面。',16,'#574735'),
    '</g>',
    '<path d="M70 899H1380" stroke="#CBB99E"/>',
    text(70,932,'设计探索稿 · 供选择包装方向与顶盖比例；未替换当前 Figma / iOS 成品',14,'#7E6C56'),
    text(1377,932,'2026.10.21',13,'#7E6C56',500,'end'),
    '</svg>'
]
target=OUT/'罐标与薄顶盖-六方案探索.svg'
target.write_text('\n'.join(parts),encoding='utf-8')
print(target)

# A second proof at the actual 390 pt phone width. The cabinet uses five columns,
# so graphic density can be assessed without trusting the enlarged study board.
base_defs=parts[0].split('<defs>',1)[1].split('</defs>',1)[0]
base_defs=re.sub(r'<clipPath id="paperClip\d+">.*?</clipPath>','',base_defs)
phone=[f'<svg xmlns="http://www.w3.org/2000/svg" width="390" height="844" viewBox="0 0 390 844"><defs>{base_defs}',
       ''.join(f'<clipPath id="paperClip{i}"><rect x="25" y="60" width="96" height="141" rx="2"/></clipPath>' for i in range(6)),
       '</defs><rect width="390" height="844" fill="#F8F4EA"/>',
       text(24,40,'8:43',19,'#171717',700),text(195,102,'膠卷冊',24,'#191817',800,'middle'),
       '<rect x="18" y="129" width="354" height="39" rx="20" fill="#E8E5DF"/>',
       '<rect x="137" y="132" width="116" height="33" rx="16" fill="#FFFFFF"/>',
       text(79,155,'拍攝中',14,'#494541',500,'middle'),text(195,155,'已成片',14,'#161514',750,'middle'),text(314,155,'匯入卷',14,'#494541',500,'middle'),
       '<rect x="8" y="189" width="374" height="456" rx="7" fill="#C7A579"/>']
for i in range(15):
    row,col=divmod(i,5)
    xx=16+col*72.4; yy=197+row*145
    if i<6:
        phone.append(f'<g transform="translate({xx:.2f} {yy:.2f}) scale(.455)">{cubby(i,0,0,films[i],False)}</g>')
    else:
        phone.append(f'<g transform="translate({xx:.2f} {yy:.2f}) scale(.455)"><rect width="146" height="298" fill="#D3B990"/><rect x="10" y="10" width="126" height="244" fill="url(#cubbyBack)"/><rect y="254" width="146" height="44" fill="url(#rail)"/></g>')
phone += ['<rect x="18" y="697" width="354" height="46" rx="23" fill="#FFFCF7"/>',
          text(195,727,'＋  匯入真實膠卷',17,'#A39E95',500,'middle'),
          '<rect x="18" y="776" width="354" height="48" rx="24" fill="#FFFCF7"/>',
          text(44,806,'搜尋卷名或膠卷名',16,'#8E8B84'),'</svg>']
phone_target=OUT/'罐标与薄顶盖-手机实尺寸预览.svg'
phone_target.write_text('\n'.join(phone),encoding='utf-8')
print(phone_target)
