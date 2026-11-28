"""Generate the station's PNGs with Python, Pillow and NumPy."""

import argparse
import math
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

from station_spec import ATLAS_ASSETS, CELL, FINISHES, PRINTS, SHEET, SURFACES, TEXTURES


def field(rng, n, size=CELL):
    low = Image.fromarray(rng.integers(0, 256, (n, n), dtype=np.uint8))
    return np.asarray(low.resize((size, size), Image.Resampling.BICUBIC), float) / 255


def tile(asset_id, family, seed, coverage_percent):
    if not 0 <= coverage_percent <= 100:
        raise ValueError("coverage_percent must be between 0 and 100")
    idx = tuple(SURFACES).index(family)
    rng = np.random.default_rng(np.random.SeedSequence([seed, asset_id, idx]))
    color, rough, metal = SURFACES[family]
    y, x = np.mgrid[0:CELL, 0:CELL] / (CELL - 1)
    broad, detail = field(rng, 5), field(rng, 21)
    grain = rng.normal(0, 2.5, (CELL, CELL))
    tone = (broad - 0.5) * 13 + (detail - 0.5) * 10 + grain
    if family == "wood":
        tone += 6 * np.sin(2 * math.pi * (y * 16 + broad * 1.2)) + 4 * np.sin(y * 400 + detail)
    if family == "linen":
        tone += 3 * (np.cos(x * 210) + np.sin(y * 288))
    if family in ("concrete", "ballast", "asphalt"):
        tone += rng.normal(0, 5 if family != "ballast" else 11, tone.shape)
    rgb = np.array(color) + tone[:, :, None]
    edge = np.maximum(np.exp(-np.minimum(x, 1-x) * 15), np.exp(-np.minimum(y, 1-y) * 15))
    streak = np.zeros_like(x)
    for _ in range(4):
        head_x, head_y = rng.uniform(0.07, 0.93), rng.uniform(0.04, 0.67)
        streak += np.exp(-((x-head_x) / rng.uniform(0.014, 0.047))**2) * np.exp(-abs(y-head_y) * 7) * (y >= head_y)
    score = 0.52*broad + 0.23*detail + 0.16*edge + 0.16*streak + 0.12*y
    mask = np.zeros_like(score, bool)
    count = round(score.size * coverage_percent / 100)
    if count:
        mask.flat[np.argpartition(score.ravel(), -count)[-count:]] = True
    pigment = (114, 80, 53) if metal > 0 or family in ("cream","teal","blue","red","ochre") else tuple(np.array(color)*0.73)
    if family == "snow":
        pigment = (164, 173, 167)
    blend = (mask * (0.2 + 0.65 * detail))[:, :, None]
    rgb = rgb * (1 - blend) + (np.array(pigment) + grain[:, :, None])*blend
    r = np.clip(rough + 0.08*(broad-0.5) + mask*0.10, 0.1, 0.99)
    m = metal * (1 - mask*0.8) * (1 + 0.07*(detail-0.5))
    orm = np.dstack((np.ones_like(x), r, m)) * 255
    return np.uint8(np.clip(rgb,0,255)), np.uint8(np.clip(orm,0,255)), mask


def paint_finish(name, seed, coverage):
    colors = Image.new("RGB", (SHEET, SHEET))
    response = Image.new("RGB", colors.size)
    for col in range(len(ATLAS_ASSETS)):
        for row, family in enumerate(SURFACES):
            rgb, orm, _ = tile(col, family, seed, coverage)
            at = (col*CELL, row*CELL)
            colors.paste(Image.fromarray(rgb), at)
            response.paste(Image.fromarray(orm), at)
    colors.save(TEXTURES / f"Depot_{name}_albedo.png")
    response.save(TEXTURES / f"Depot_{name}_orm.png")


def print_sheet():
    atlas = Image.new("RGB", (SHEET,SHEET), (86,87,74))
    paper, ink, aqua, seal = (222,210,174), (49,55,48), (40,83,85), (149,62,48)
    typefaces = {"bold":"arialbd.ttf","narrow":"ARIALNB.TTF","regular":"arial.ttf","type":"courbd.ttf"}

    def font(key, size):
        family = typefaces[key]
        search = [Path("C:/Windows/Fonts") / family,
                  Path("/usr/share/fonts/truetype/dejavu") / ("DejaVuSansMono.ttf" if key == "type" else "DejaVuSans-Bold.ttf")]
        return ImageFont.truetype(str(next(p for p in search if p.exists())), size)

    for index,(key,(x,y,w,h)) in enumerate(PRINTS.items()):
        board = Image.new("RGB",(w,h), paper)
        d = ImageDraw.Draw(board)
        def middle(s, yy, size, color=ink, face="narrow"):
            f = font(face,size)
            while d.textlength(s,font=f) > w*0.92:
                size -= 1
                f = font(face,size)
            d.text((w/2,yy), s, font=f, fill=color, anchor="mm")
        def line(s, xx, yy, size=19, color=ink, face="type"):
            d.text((xx,yy),s,fill=color,font=font(face,size),anchor="lt")
        if key in ("station","ticket","platform","arrow","staff","plate"):
            bg = aqua if key in ("station","arrow","ticket") else (52,68,75)
            d.rectangle((0,0,w,h), fill=bg)
            d.rounded_rectangle((7,7,w-8,h-8), radius=9, outline=paper, width=3)
            if key == "station":
                middle("ОЛЬХОВЫЙ ПОСТ", h*0.43, 140, paper,"bold")
                middle("В О С Т О Ч Н О Е   Д Е П О", h*0.83, 32, (205,190,139))
            elif key == "ticket":
                middle("КАССА  № 2",h*0.48,89,paper,"bold")
                middle("СПРАВКИ  •  ПОИСК РОДНЫХ",h*0.79,26,paper)
            elif key == "platform":
                middle("1",h*0.38,104,paper,"bold")
                middle("ПЛАТФОРМА",h*0.8,31,paper)
            elif key == "arrow":
                middle("ПЛАТФОРМА  1    →",h*0.51,68,paper,"bold")
            elif key == "staff":
                middle("СЛУЖЕБНЫЙ ВХОД",h*0.54,39,paper)
            else:
                middle("ВОДОНАПОРНАЯ БАШНЯ  •  1968",h*0.55,42,paper)
        elif key == "clock":
            d.rectangle((0,0,w,h), fill=aqua)
            cx,cy,r = w/2,h/2,w*0.47
            d.ellipse((cx-r,cy-r,cx+r,cy+r), fill=paper, outline=(46,55,55), width=12)
            for minute in range(60):
                a = minute*math.pi/30
                inner = r*(0.79 if minute%5==0 else 0.9)
                d.line((cx+math.sin(a)*inner,cy-math.cos(a)*inner,cx+math.sin(a)*r*.94,cy-math.cos(a)*r*.94),fill=ink,width=7 if minute%5==0 else 2)
            for hour in range(1,13):
                a=hour*math.pi/6
                d.text((cx+math.sin(a)*r*.68,cy-math.cos(a)*r*.68),str(hour),font=font("narrow",31),fill=ink,anchor="mm")
            for ang, length, width in [(8.28*math.pi/6,r*.47,12),(17*math.pi/30,r*.76,7)]:
                d.line((cx,cy,cx+math.sin(ang)*length,cy-math.cos(ang)*length),fill=ink,width=width)
            d.ellipse((cx-9,cy-9,cx+9,cy+9),fill=seal)
        elif key == "timetable":
            d.rectangle((0,0,w,125),fill=aqua)
            middle("РАСПИСАНИЕ ПОЕЗДОВ",48,57,paper)
            middle("ОЛЬХОВЫЙ ПОСТ  /  ЗИМНЕЕ ДВИЖЕНИЕ",95,23,paper)
            line("ПОЕЗД      НАЗНАЧЕНИЕ       ОТПР.   ПУТЬ",22,151,25)
            for n,(num,place,time) in enumerate([("612","СЕВЕРНАЯ","06.40"),("418","ЛЕСНАЯ","08.17"),("305","РЕЧНАЯ","11.25"),("610","СЕВЕРНАЯ","16.10"),("201","ПОЛЕВОЙ","19.35")]):
                yy=214+n*69
                d.line((20,yy-12,w-21,yy-12),fill=(138,138,113),width=2)
                line(num,30,yy,31); line(place,164,yy,31); line(time,518,yy,31); line("1",706,yy,31)
            d.rectangle((356,513,w-27,622),fill=(206,168,117),outline=seal,width=4)
            line("РЕЙСЫ ОТМЕНЕНЫ",380,530,32,seal)
            line("СПРАВКИ В КАССЕ № 2",376,573,24,ink)
        elif key == "missing":
            d.rectangle((13,13,w-14,h-14),outline=ink,width=3)
            middle("РОЗЫСК",57,55,seal,"bold")
            middle("ГАЛИНА КОВАЛЬ",113,32)
            d.rectangle((43,157,162,306), fill=(164,158,135),outline=ink,width=3)
            d.ellipse((77,180,129,240),fill=(75,72,60)); d.polygon([(55,290),(67,252),(100,230),(133,250),(151,290)],fill=(82,79,65))
            line("ВИДЕЛИ ЕЁ?",178,182,21); line("СООБЩИТЕ",180,228,21); line("ДЕЖУРНОМУ",178,262,21)
            middle("ЕЁ ДОЧЬ ЖДЁТ КАЖДОЕ УТРО",365,23)
            d.line((32,398,w-32,398),fill=seal,width=3)
            middle("У КАССЫ № 2",442,36,seal)
        elif key == "news":
            line("ОБЪЯВЛЕНИЕ",26,27,42,seal,"narrow")
            d.line((25,83,w-24,83),fill=ink,width=4)
            for i,s in enumerate(["ПОСАДКА ПРЕКРАЩЕНА","ДО ОСОБОГО","РАСПОРЯЖЕНИЯ.","","ОБОГРЕВ И КИПЯТОК —","В ЗДАНИИ ДЕПО.","","ДЕЖУРНЫЙ ПО СТАНЦИИ"]):
                line(s,28,118+i*37,21)
        elif key == "register":
            line("ЖУРНАЛ ДЕЖУРНОГО",17,15,25,ink,"narrow")
            for i in range(7):
                yy=65+i*29
                d.line((12,yy,w-12,yy),fill=(144,153,137),width=1)
                if i<5: line(["06.00","06.40","07.10","08.17","08.35"][i],22,yy+2,14,aqua)
            d.line((88,57,88,h-5),fill=seal,width=2)
        elif key == "blanket":
            d.rectangle((0,0,w,h),fill=(137,145,120))
            for xx in range(0,w,46):
                d.rectangle((xx,0,xx+11,h),fill=(80,103,99))
                d.line((xx+15,0,xx+15,h),fill=(190,170,120),width=3)
            for yy in range(0,h,42):
                d.rectangle((0,yy,w,yy+9),fill=(102,91,73))
        rng=np.random.default_rng(770+index)
        pixels=np.asarray(board,dtype=float)
        variation=rng.normal(0,2.8,(h,w,1))
        atlas.paste(Image.fromarray(np.uint8(np.clip(pixels+variation,0,255))),(x,y))
    atlas.save(TEXTURES / "Depot_print.png")


def boot_sheet():
    # Raking light catches the ridge at the toe. Each successive print fades into the snow.
    rng = np.random.default_rng(1329)
    sheet = Image.new("RGBA", (256,1024), (130,145,151,0))
    for i in range(11):
        shoe = Image.new("RGBA",(46,76))
        d = ImageDraw.Draw(shoe)
        fade = .34 + .52 * (1 - abs(i - 4)/8)
        d.ellipse((8,3,38,49),fill=(193,205,207,int(128*fade)))
        d.ellipse((8,6,38,53),fill=(94,107,113,int(148*fade)))
        d.rounded_rectangle((13,40,34,68),5,fill=(95,105,109,int(131*fade)))
        for k in range(4):
            y=14+k*7
            d.line((12,y,22,y+3,33,y-1),fill=(172,180,179,int(152*fade)),width=3)
        d.line((15,58,31,60),fill=(178,185,182,int(138*fade)),width=4)
        shoe=shoe.rotate(float(rng.uniform(-15,11)),resample=Image.Resampling.BICUBIC,expand=True)
        xx=int(100 + 13*np.sin(i*.72) + (-16 if i%2 else 16) + rng.integers(-4,5))
        sheet.alpha_composite(shoe,(xx,28+int(i*87+rng.uniform(-4,4))))
    sheet.filter(ImageFilter.GaussianBlur(.65)).save(TEXTURES/"Depot_bootprints.png")


if __name__ == "__main__":
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--finish",choices=tuple(FINISHES))
    cli.add_argument("--seed",type=int)
    cli.add_argument("--coverage-percent",type=float)
    args=cli.parse_args()
    TEXTURES.mkdir(parents=True,exist_ok=True)
    for name,(seed,coverage) in FINISHES.items():
        if args.finish and name != args.finish: continue
        paint_finish(name,seed if args.seed is None else args.seed,coverage if args.coverage_percent is None else args.coverage_percent)
    print_sheet()
    boot_sheet()
