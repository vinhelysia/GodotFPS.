"""East Depot kit. Blender is Z-up. Front faces point toward -Y."""

from math import cos, pi, radians, sin, tau
import random

from mathutils import Matrix, Vector


def ticket_office(m):
    b=m.box
    # One staffed room. The service aperture faces the square. The door is on its right.
    b((0,0,-.055),(5.8,3.4,.11),"concrete",solid=True)
    b((0,1.63,1.43),(5.8,.14,2.86),"cream",solid=True)
    b((-2.83,0,1.43),(.14,3.4,2.86),"teal",solid=True)
    for y,ln in [(-1.24,.92),(1.53,.34)]:
        b((2.83,y,1.43),(.14,ln,2.86),"cream",solid=True)
    b((2.83,.29,2.64),(.14,2.14,.44),"cream",solid=True)
    for x,ln in [(-2.32,1.16),(2.25,1.3)]:
        b((x,-1.63,1.43),(ln,.14,2.86),"teal",solid=True)
    b((-.07,-1.63,.515),(3.34,.16,1.03),"teal",solid=True)
    b((-.07,-1.63,2.62),(3.34,.16,.48),"cream",solid=True)
    for x in [-2.84,-1.74,1.61,2.84]:
        b((x,-1.717,1.43),(.10,.075,2.86),"cream")
    for x in [-2.84,2.84]:
        b((x,1.67,1.43),(.104,.115,2.86),"blue")
    for i in range(27):
        x=-2.73+i*.21
        b((x,-1.725,.49),(.035,.032,.93),"blue" if i%8==0 else "teal")
    for i in range(13):
        y=-1.5+i*.25
        b((-2.92,y,1.45),(.028,.043,2.68),"blue")
    b((-.07,-1.83,1.04),(3.58,.53,.095),"wood",solid=True)
    b((-.07,-2.075,1.045),(3.6,.048,.07),"zinc")
    for x in [-1.68,-.39,.63,1.57]:
        b((x,-1.649,1.72),(.065,.095,1.33),"cream",solid=True)
    b((-.06,-1.657,2.12),(3.32,.088,.064),"cream")
    for x,w in [(-1.045,1.21),(.12,.93),(1.10,.84)]:
        b((x,-1.625,2.24),(w,.035,.19),"glass",solid=True)
    for x,w in [(-1.04,1.18),(1.10,.82)]:
        b((x,-1.625,1.58),(w,.035,.95),"glass",solid=True)
    # Open central hatch. A desk, lamp, register and radiator are visible from outside.
    b((-.20,-.93,.92),(3.9,.78,.13),"wood",solid=True)
    for x in [-1.97,1.49]:
        b((x,-.91,.46),(.22,.67,.92),"teal",solid=True)
    b((-.13,-.89,.996),(.53,.33,.025),"linen",top_label="register",angle=-.12)
    m.lathe(.35,-1.10,[(.99,.042),(1.00,.052),(1.112,.057),(1.117,.060),(1.117,.047),(1.012,.043)],"red",12,hollow=True)
    m.lathe(.35,-1.10,[(1.085,.044),(1.088,.046)],"dark",12)
    m.rod((.398,-1.10,1.095),(.438,-1.10,1.089),.010,"red",6)
    m.rod((.438,-1.10,1.089),(.438,-1.10,1.041),.010,"red",6)
    m.rod((.438,-1.10,1.041),(.396,-1.10,1.032),.010,"red",6)
    b((-1.13,-.77,1.02),(.27,.23,.07),"dark")
    m.rod((-1.13,-.77,1.05),(-1.13,-.72,1.43),.026,"zinc")
    m.lathe(-1.13,-.75,[(1.37,.15),(1.46,.07),(1.47,.045)],"teal")
    m.lathe(-1.13,-.75,[(1.36,.115),(1.37,.12)],"light")
    for i in range(10):
        b((-2.0+i*.115,1.45,.63),(.076,.15,.49),"cream")
    b((-1.46,1.45,.43),(1.17,.1,.075),"steel")
    b((-1.46,1.45,.83),(1.17,.1,.075),"steel")
    for x in [-1.91,-1.1,.90,1.75]:
        b((x,1.38,1.84),(.5,.30,.052),"wood")
        for j in range(3):
            b((x-.13+j*.10,1.4,2.04),(.077,.19,.33),["blue","red","cream"][j])
    b((-1.90,1.14,.44),(.56,.48,.082),"wood",solid=True)
    for x in [-2.10,-1.70]:
        for y in [.96,1.33]: b((x,y,.22),(.055,.055,.44),"steel")
    b((-1.90,1.345,.73),(.52,.065,.38),"wood")
    for y in [-.78,1.36]: b((2.914,y,1.19),(.08,.075,2.38),"blue")
    b((2.915,.29,2.435),(.09,2.21,.095),"blue")
    # A flush landing carries the player over the raised office floor without a vertical lip.
    b((2.88,.29,-.055),(.38,1.97,.11),"concrete",solid=True)
    m.poly_z([(3.065,-.695),(3.66,-.695),(3.66,1.275),(3.065,1.275)],
        -.14,[0,-.096,-.096,0],"concrete",solid=True)
    b((.0,0,2.92),(6.22,3.93,.16),"blue",solid=True)
    roof=[(-3.1,-1.96),(3.1,-1.96),(3.1,1.96),(-3.1,1.96)]
    m.poly_z(roof,[3.0]*4,[3.13,3.13,3.03,3.03],"zinc")
    m.poly_z([(-3.05,-1.89),(-1.9,-1.93),(-1.57,-1.72),(-.46,-1.83),(.16,-1.63),(.92,-1.86),(1.67,-1.81),(2.32,-1.9),(3.0,-1.75),(3.05,1.76),(-3.05,1.92)],3.085,3.15,"snow")
    b((-.06,-1.996,2.80),(3.92,.10,.66),"blue",label="ticket")
    b((-.06,-2.01,2.416),(3.82,.15,.07),"dark")
    b((-.06,-2.033,2.378),(3.43,.067,.034),"light")


def fascia(m):
    for x in [-6.1,-3.0,0,3.0,6.1]:
        m.box((x,.10,0),(.16,.28,1.26),"steel")
    m.box((0,-.105,0),(14.12,.16,1.73),"blue",label="station")
    for z in [-.883,.883]:
        m.box((0,-.12,z),(14.24,.23,.07),"cream")
    m.box((0,-.11,.944),(14.19,.22,.055),"snow")


def canopy(m):
    b=m.box
    for x in [-5.5,0,5.5]:
        b((x,.94,.075),(.52,.50,.15),"concrete",solid=True)
        b((x,.94,.175),(.42,.41,.06),"zinc")
        b((x,.94,1.80),(.20,.20,3.25),"teal",solid=True)
        for dx in [-.14,.14]:
            for dy in [-.12,.12]: m.lathe(x+dx,.94+dy,[(.205,.027),(.23,.027)],"dark",6)
        m.beam((x,.94,3.11),(x,-1.44,3.50),.105,.14,"steel")
        m.beam((x,.94,2.43),(x,-.91,3.42),.12,.14,"teal")
        m.beam((x,.94,3.1),(x,1.55,3.24),.12,.14,"teal")
    for yy,zz in [(-1.47,3.43),(.91,3.25),(1.5,3.17)]:
        b((0,yy,zz),(11.86,.105,.15),"blue")
    canopy_xy=[(-5.98,-1.58),(5.98,-1.58),(5.98,1.64),(-5.98,1.64)]
    m.poly_z(canopy_xy,[3.52,3.52,3.23,3.23],[3.62,3.62,3.33,3.33],"zinc",solid=True)
    m.poly_z(canopy_xy,[3.62,3.62,3.33,3.33],[3.67,3.67,3.40,3.40],"snow")
    for i in range(18):
        x=-5.77+i*.674
        m.beam((x,-1.56,3.68),(x,1.60,3.409),.033,.041,"zinc")
    b((0,-1.58,3.52),(12.03,.13,.22),"teal")
    b((0,-1.65,3.515),(11.96,.018,.037),"cream")
    for x in [-2.8,2.8]:
        b((x,.18,3.22),(1.08,.26,.12),"steel")
        b((x,.18,3.145),(.90,.19,.052),"light")
    for x in [-4.1,-1.4,1.4,4.1]:
        b((x,1.02,2.52),(2.64,.11,.12),"teal")


def bench(m):
    for x in [-1.19,1.19]:
        m.beam((x,-.29,.055),(x,-.19,.49),.074,.09,"teal")
        m.beam((x,.30,.055),(x,.16,.50),.074,.09,"teal")
        m.box((x,0,.46),(.1,.65,.084),"teal")
        m.beam((x,.19,.42),(x,.34,.91),.065,.08,"teal")
        for y in [-.28,.28]: m.box((x,y,.045),(.19,.15,.09),"steel")
    for j in range(4):
        m.box((0,-.218+j*.145,.512),(2.94,.123,.073),"wood",solid=True)
    for j in range(2):
        m.box((0,.285+j*.023,.73+j*.15),(2.94,.070,.105),"wood",solid=True)
    for x in [-1.15,1.15]:
        for y in [-.215,.077,.215]: m.lathe(x,y,[(.549,.012),(.555,.012)],"dark",6)


def notice_board(m):
    for x in [-1.08,1.08]:
        m.box((x,.09,1.18),(.13,.14,2.35),"teal",solid=True)
        m.box((x,.09,.095),(.27,.25,.19),"concrete",solid=True)
    m.box((0,0,1.62),(2.46,.11,1.4),"wood",solid=True)
    m.box((-.48,-.063,1.65),(1.30,.020,1.12),"cream",label="timetable")
    m.box((.62,-.067,1.70),(.56,.022,.79),"linen",label="missing")
    m.box((.84,-.072,1.22),(.43,.022,.36),"cream",label="news")
    for x in [-1.22,1.22]: m.box((x,-.025,1.62),(.072,.13,1.47),"teal")
    m.box((0,-.02,.92),(2.50,.16,.075),"teal")
    m.box((0,-.04,2.36),(2.63,.42,.10),"blue")
    m.box((-.08,-.025,2.421),(2.40,.32,.041),"snow")
    for x in [-1.05,.37,.84]:
        m.box((x,-.093,2.03),(.052,.018,.027),"ochre")


def horn(m):
    m.box((0,.02,0),(.38,.075,.44),"steel")
    for x in [-.135,.135]:
        for z in [-.15,.15]: m.rod((x,-.055,z),(x,-.015,z),.024,"zinc",6)
    m.beam((0,-.01,.04),(0,-.42,.10),.095,.1,"steel")
    for x,angle in [(-.19,-.22),(.19,.25)]:
        m.beam((0,-.35,.07),(x,-.42,.16),.065,.077,"teal")
        m.transform = Matrix.Translation((x,-.37,.17)) @ Matrix.Rotation(angle,4,"Z") @ Matrix.Rotation(radians(97),4,"X")
        m.lathe(0,0,[(-.077,.073),(.09,.073),(.16,.055)],"blue",12)
        m.lathe(0,0,[(.11,.058),(.23,.089),(.48,.258),(.51,.25),(.475,.225),(.23,.071),(.118,.041)],"cream",16,hollow=True)
        m.lathe(0,0,[(.47,.255),(.485,.268),(.516,.263),(.522,.242),(.50,.239)],"zinc",16,hollow=True)
        m.lathe(0,0,[(.145,.052),(.27,.032),(.29,.015)],"dark",10)
        m.transform=Matrix.Identity(4)


def clock(m):
    m.box((0,0,0),(.22,.14,.36),"teal")
    m.beam((0,-.055,.09),(0,-.62,.09),.08,.09,"steel")
    m.beam((0,-.055,-.11),(0,-.47,.09),.06,.06,"teal")
    m.box((0,-.59,-.37),(.88,.24,.89),"teal",label="clock")
    m.box((0,-.58,.095),(.95,.34,.086),"snow")


def platform(m, ramp=False):
    width=4.14
    length=4.0 if ramp else 8.0
    poly=[(-width/2,-length/2),(width/2,-length/2),(width/2,length/2),(-width/2,length/2)]
    z=[-.065,-.065,.27,.27] if ramp else [.27]*4
    m.poly_z(poly,-.14 if ramp else -.045,z,"concrete",solid=True)
    if not ramp:
        for j in range(4):
            y=-3+j*2
            m.box((width/2-.21,y,.276),(.16,1.94,.012),"ochre")
            m.box((0,y-.96,.272),(width-.09,.027,.009),"dark")
    else:
        for x in [-width/2+.21,width/2-.21]:
            strip=[(x-.08,-1.98),(x+.08,-1.98),(x+.08,1.98),(x-.08,1.98)]
            m.poly_z(strip,[-.063,-.063,.268,.268],[-.054,-.054,.277,.277],"ochre")


def rail(m):
    # Standard broad-gauge branch. Rail heads are 1.52 m apart at their inner faces.
    length=8.0
    cross=[(-1.5,-.025),(1.5,-.025),(1.50,.027),(1.22,.12),(-1.22,.12),(-1.50,.027)]
    m.rings([[(x,.5*length,z) for x,z in cross],[(x,-.5*length,z) for x,z in cross]],"ballast")
    for j in range(13):
        y=-4+(j+.5)*8/13
        m.box((0,y,.138),(2.45,.217,.076),"wood",angle=.008*sin(j*6.3+1.3))
        for x in [-.795,.795]:
            m.box((x,y,.181),(.249,.16,.027),"dark")
    profile=[(-.085,.188),(.085,.188),(.084,.204),(.019,.220),(.014,.265),(.043,.28),(.043,.305),(-.043,.305),(-.043,.28),(-.014,.265),(-.019,.22),(-.084,.204)]
    for xc in [-.803,.803]:
        m.rings([[(xc+x,4,z) for x,z in profile],[(xc+x,-4,z) for x,z in profile]],"zinc",solid=True)
    # Low walk-over collision keeps individual sleepers from snagging the player.
    m.poly_z([(-1.38,-4),(1.38,-4),(1.38,4),(-1.38,4)],-.025,.105,"ballast",solid=True)


def buffer(m):
    for x in [-.80,.80]:
        m.beam((x,-1.04,.24),(x,.48,1.15),.135,.15,"steel",solid=True)
        m.beam((x,.76,.24),(x,.45,1.16),.13,.13,"steel")
        m.box((x,0,.21),(.27,2.25,.12),"dark")
    m.box((0,.49,1.17),(2.63,.23,.32),"red",solid=True)
    for x in [-.79,.79]:
        m.rod((x,.44,1.17),(x,.14,1.17),.10,"dark",12)
        m.rod((x,.14,1.17),(x,.065,1.17),.19,"zinc",12)
    m.box((0,.49,1.35),(2.45,.20,.052),"snow")


def yard_lamp(m):
    m.lathe(0,0,[(-.08,.27),(.17,.27),(.25,.17),(1.10,.16)],"concrete",8,solid=True)
    m.lathe(0,0,[(.20,.16),(.30,.13),(1.35,.13),(1.5,.075),(5.45,.064)],"teal",10,solid=True)
    m.beam((0,0,5.18),(.16,0,5.63),.095,.095,"teal")
    m.beam((.16,0,5.63),(1.10,0,5.85),.09,.09,"teal")
    m.beam((1.1,0,5.85),(1.26,0,5.58),.08,.08,"steel")
    m.lathe(1.26,0,[(5.44,.31),(5.49,.32),(5.64,.12),(5.67,.065)],"blue",12)
    m.lathe(1.26,0,[(5.39,.17),(5.435,.26),(5.46,.28)],"light",12)
    m.box((0,-.144,.8),(.105,.04,.29),"steel")


def water_tower(m):
    m.lathe(0,0,[(-.13,1.85),(.26,1.85),(.36,1.68),(7.60,1.38),(8.10,1.58)],"brick",16,solid=True)
    for z,r in [(.43,1.72),(3.2,1.59),(6.6,1.47),(7.8,1.55)]:
        m.lathe(0,0,[(z-.05,r),(z+.07,r)],"cream",16)
    m.lathe(0,0,[(7.78,1.45),(8.72,2.47),(8.85,2.52),(12.18,2.5),(12.29,2.59)],"teal",20)
    for z,r in [(8.82,2.55),(9.8,2.535),(10.91,2.535),(12.22,2.60)]:
        m.lathe(0,0,[(z-.052,r),(z+.052,r)],"steel",20)
    for i in range(16):
        a=tau*i/16
        m.rod((2.5*cos(a),2.5*sin(a),8.9),(2.5*cos(a),2.5*sin(a),12.12),.028,"zinc",6)
    m.lathe(0,0,[(12.23,2.75),(12.34,2.79),(13.91,.32)],"blue",20)
    m.lathe(0,0,[(12.35,2.75),(12.43,2.67),(13.95,.29)],"snow",20)
    m.lathe(0,0,[(13.90,.29),(14.27,.24),(14.35,.34),(14.55,.04)],"zinc",12)
    for z in [2.15,5.15]:
        for a in [0,pi/2,pi,1.5*pi]:
            m.transform=Matrix.Rotation(a,4,"Z")
            r=1.65-.038*z
            m.box((0,-r,z),(.55,.12,.93),"cream")
            m.box((0,-r-.08,z),(.37,.07,.72),"dark")
            m.box((0,-r-.125,z),(.05,.045,.72),"zinc")
            m.box((0,-r-.125,z),(.39,.045,.048),"zinc")
    m.transform=Matrix.Identity(4)
    for x in [-.23,.23]:
        m.rod((x,1.91,.5),(x,1.91,8.65),.038,"dark")
    for i in range(23):
        z=.7+i*.35
        m.rod((-.24,1.91,z),(.24,1.91,z),.029,"zinc",6)
    m.box((0,-1.7,1.33),(.98,.084,1.89),"dark")
    m.box((0,-1.75,1.83),(.82,.022,.20),"steel",label="plate")


def luggage(m):
    # Cases made from pressed fibre and leather, left beside the waiting bench.
    for x,y,z,w,d,h,angle,mat in [(-.38,.10,0,.82,.47,.55,-.14,"hide"),(.39,-.09,0,.64,.39,.46,.14,"blue"),(-.43,.12,.55,.68,.38,.22,-.035,"linen")]:
        m.transform=Matrix.Translation((x,y,z)) @ Matrix.Rotation(angle,4,"Z")
        cuts=.047
        outline=[(-w/2+cuts,-d/2),(w/2-cuts,-d/2),(w/2,-d/2+cuts),(w/2,d/2-cuts),(w/2-cuts,d/2),(-w/2+cuts,d/2),(-w/2,d/2-cuts),(-w/2,-d/2+cuts)]
        m.poly_z(outline,.009,h,mat,solid=True)
        for xx in [-w*.29,w*.29]:
            m.box((xx,0,h+.006),(.039,d-.046,.019),"wood")
            m.box((xx,-d/2-.004,h*.5),(.039,.016,h-.022),"wood")
            m.box((xx,-d/2-.017,h*.7),(.05,.021,.061),"ochre")
        for xx in [-.082,.082]: m.box((xx,0,h+.037),(.034,.038,.075),"dark")
        m.box((0,0,h+.073),(.190,.044,.033),"wood")
        if z > .5:
            m.box((-.16,.025,h+.021),(.28,d+.05,.043),"linen",top_label="blanket")
            m.box((-.16,-d/2-.017,h-.060),(.28,.031,.18),"linen",label="blanket")
    m.transform=Matrix.Identity(4)


def paving(m):
    # A thin, cleared forecourt surface follows Town's existing ground collision.
    m.box((0,0,.022),(7.98,3.98,.035),"asphalt")
    for iy in range(4):
        yc=-1.98+iy*.99
        m.box((0,yc,.041),(7.96,.018,.006),"dark")
        for k in range(4):
            xx=-3.65+2*k+(iy%2)*.77
            if xx<3.96: m.box((xx,yc+.49,.042),(.020,.96,.006),"dark")


def windrow(m):
    # One shovelled bank, tapered to its tips and slumped toward the uncleared side.
    rng=random.Random(270)
    sections=[]
    for i in range(14):
        t=i/13
        x=-3.28+t*6.56
        bulk=.055+.945*sin(pi*t)**.69
        y=.11*sin(t*8.6)+.035*sin(t*15)
        wide=(.42+rng.uniform(-.09,.11))*bulk
        h=(.23+rng.uniform(-.045,.075))*bulk
        sections.append([(x,y-wide,-.041),(x,y+wide,-.041),
            (x,y+wide*1.04,.026*bulk),(x,y+wide*.61,h*.69),
            (x,y+wide*.09,h),(x,y-wide*.55,h*.79),(x,y-wide*1.08,.026*bulk)])
    m.rings(sections,"snow",solid=True)


def boot_trail(m):
    m.box((0,0,.002),(1.35,5.65,.004),"footprints",top_label="trail")


def platform_sign(m):
    for x in [-1.88,1.88]:
        m.box((x,0,1.86),(.10,.12,3.69),"teal",solid=True)
        m.box((x,0,.09),(.24,.24,.18),"concrete")
    m.box((0,0,2.88),(4.05,.12,.79),"blue",label="station")
    m.box((0,.073,2.88),(4.05,.045,.79),"blue",label="station",angle=pi)
    m.box((0,0,3.3),(4.12,.20,.056),"snow")
    m.box((1.87,-.012,1.94),(.67,.14,.39),"blue",label="platform")


MODELS = {
    "TicketOffice":ticket_office, "StationFascia":fascia, "PlatformCanopy":canopy,
    "PassengerBench":bench, "NoticeBoard":notice_board, "HornSpeaker":horn,
    "StationClock":clock, "PlatformSlab":platform, "RailPanel":rail,
    "BufferStop":buffer, "YardLamp":yard_lamp, "WaterTower":water_tower,
    "EvacueeLuggage":luggage, "ForecourtPaving":paving, "PlatformSign":platform_sign,
    "PlatformRamp":lambda m: platform(m,True), "SnowWindrow":windrow, "BootTrail":boot_trail,
}
