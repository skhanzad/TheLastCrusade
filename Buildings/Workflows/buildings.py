"""One independent exterior model per character, both factions."""
from stonework import *
import stonework as st

def royal():
    block(10,7,11.4)
    for z in [3.84,7.56]:
        band(10,7,z)
        windows(10,7,z+.788,4,3,'grand',height=1.945,ww=.96)
    parapet(10,7,11.4)
    for i in [-1,1]:
        for j in [-1,1]:
            drum(i*4.969,j*3.534,0,1.743,12.59 if j>0 else 10.37,'Slate')
    with at(0,0,11.49):
        block(5.831,4.44,2.061)
        roof(5.831,4.44,2.061,2.233)
        windows(5.831,4.44,.65,3,2,'slit',height=.883)
    with at(0,-4.351):
        block(5.751,2.869,5.88)
        door(0,-1.435,0,2.93,4.274,True)
        parapet(5.751,2.869,5.88)
        for i in (-1,1):banner(i*2.346,-1.68,2.788,.811,2.257)
    flag(.053,0,15.846,1.22)
    stairs(0,-5.947,0,3.911,.199,2)
    stock(-4.689,-6.341)
def chapter():
    block(8.924,5.978,5.958)
    band(8.924,5.978,3.034)
    roof(8.924,5.978,5.958,3.054,'Tile')
    windows(8.924,5.978,3.784,4,3,'grand',False)
    window(.98,-2.992,3.784,.8,1.409)
    windows(8.924,5.978,1.158,4,2,'slit',False)
    with at(-2.396,-3.2):
        block(3.59,2.842,7.738)
        parapet(3.59,2.842,7.738)
        door(0,-1.421,0,1.713,2.785,True)
        banner(0,-1.621,4.245,1.412,2.826)
        flag(.64,.279,7.79)
    lean(2.05,-3,3.473,4.271,2.31,'Slate')
    rack(2.727,-3.648)
    barrel(.828,-4.952)
    banner(3.03,-3.204,3.579,.984,2.321)
def garrison():
    block(10.23,5.343,3.912)
    windows(10.23,5.343,1.243,5,2,'slit',False)
    for i in [-1,1]:window(3.4*i,-2.673,1.126,.788,1.446,'grand')
    door(0,-2.675,0,1.815,2.657)
    if st.E:
        parapet(10.23,5.343,3.912)
        squareTower(3.127,1.123,3.841,3.592,6.896)
        arcade(0,-5.147,0,9.684,4,3.148)
        box('Boards',0,-3.845,3.537,10.17,3.046,.152)
        for i in [-1,1]:banner(2.416*i,-5.419,1.749,.82,1.846)
    else:
        roof(10.23,5.343,3.912,2.555,'Tile')
        lean(0,-2.676,3.715,9.64,2.255,'Slate')
        chimney(-3,1,3.55,3.379)
        for i in [-1,1]:banner(1.546*i,-2.886,1.619,.762,1.819)
    rack(-3.5,-4.406);rack(3.461,-4.442)
    barrel(-5.286,-2.44)
def smithy():
    block(6.56,4.462,3.919,'Fieldstone',False)
    roof(6.56,4.462,3.919,2.244,'Tile')
    chimney(1.43,-1.86,3.32,4.62)
    chimney(2.306,-1.85,3.31,3.776)
    door(-1.921,-2.239,0,1.32,2.681)
    windows(6.56,4.462,1.087,3,2,'slit',False)
    lean(0,-2.24,3.685,6.677,2.993,'Boards')
    forge(1.596,-2.837)
    with at(-3.277,-.44,0,-pi/2):rack(0,-.332,True)
    stock(-2.646,-4.38)
    barrel(3.95,-1.335)
    rack(4.103,-3.62,True)
def manor():
    block(8.891,5.8,3.163)
    windows(8.891,5.8,.954,4,3,'grand',False)
    box('Plaster',0,0,3.164,9.32,6.156,3.013)
    timber(9.32,6.156,3.161,3.04)
    windows(9.32,6.156,3.966,5,3,'arch')
    roof(9.32,6.156,6.19,3.477,'Slate','Plaster')
    door(0,-2.901,0,1.823,2.816)
    for x in [-2.935,2.935]:window(x,-2.905,.931,.81,1.511)
    for x in [-2.42,0,2.42]:
        with at(x,-2.141,6.452,pi/2):
            box('Plaster',0,0,0,1.494,1.39,1.326)
            roof(1.49,1.39,1.32,.896,'Slate','Plaster')
        window(x,-2.891,6.619,.55,.883)
    chimney(-3.54,.578,5.72,4.852)
    drum(4.317,-2.21,0,1.427,7.189,'Slate')
    for x in [-2.581,2.581]:banner(x,-3.304,3.226,.977,2.729,'Blue')
    lean(0,-2.998,3.282,3.78,1.427,'Tile')
def towerhouse():
    squareTower(-1.26,.145,5.271,5.778,8.752)
    with at(-1.26,.145,8.821):
        roof(4.631,4.945,.02,2.566,'Tile')
    drum(-3.614,2.084,0,1.314,9.498,'Slate')
    banner(-1.29,-3.014,4.326,1.573,3.194,'Green')
    with at(2.429,-.939):
        block(4.357,5.285,3.694)
        roof(4.357,5.285,3.694,2.641,'Tile')
        door(.263,-2.646,0,1.438,2.421,True)
        windows(4.357,5.285,.994,2,2,'shutter',False,1.122,.592)
    fence(-2.319,-4.139,4.442)
    stock(-.962,-3.426)
def cottage():
    block(6.462,4.492,3.031,'Plaster',False)
    timber(6.462,4.492,.47,2.562)
    roof(6.462,4.492,3.034,2.242,'Thatch','Plaster')
    chimney(-1.714,.461,3.002,2.801)
    windows(6.462,4.492,1.074,3,2,'shutter',False,1.027,.65)
    window(-1.946,-2.256,1.076,.795,1.049,'shutter')
    window(2.022,-2.256,1.076,.795,1.049,'shutter')
    door(0,-2.258,0,1.107,2.257)
    with at(3.237,0,0,pi/2):lean(0,0,2.913,4.16,2.625,'Thatch')
    stock(4.613,-1.499,True)
    stock(4.77,-.462,True)
    barrel(3.368,-2.944)
    fence(-4.367,-.838,5.883,pi/2);fence(-3.115,-3.78,2.519)
    stock(-2.689,-2.953,True)
    for j in range(3):beam('Oak',(3.68+j*.134,-3,0),(3.419+j*.106,-2.248,2.079),.063)
def bakery():
    block(6.594,4.865,3.014,'Plaster',False)
    box('Plaster',0,0,3.014,6.95,5.25,2.849)
    timber(6.95,5.25,3.013,2.854)
    windows(6.95,5.25,3.865,3,2,'shutter',True,1.206,.781)
    roof(6.95,5.25,5.851,2.387,'Tile','Plaster')
    door(-2.204,-2.445,0,1.192,2.364)
    for u in [.394,1.656]:window(u,-2.449,1.031,.868,1.559)
    awning_stall(1.03,-2.609,0)
    with at(4.215,.254):
        cyl('Fieldstone',0,0,0,1.358,.929)
        lathe('Brick',0,0,.898,[(0,1.316),(.616,1.287),(1.151,.983),(1.561,.44)])
        chimney(0,0,2.426,1.735)
        arch('Black',0,-1.278,.82,1.241,1.127,.162)
    stock(4.166,-1.93);jar(-3.235,-3.075)
def monastery():
    with at(0,2.294):
        block(10.757,3.846,4.75)
        roof(10.757,3.846,4.747,1.82,'Tile')
        door(0,-1.924,0,1.793,2.765,True)
        windows(10.757,3.846,1.278,5,2,'arch',False)
    for sign in [-1,1]:
        with at(4.079*sign,-1.331):
            box('Cobbles',0,0,0,2.563,6.694,.082)
            box(West,sign*1.046,0,0,.459,6.684,3.259)
            with at(a=pi/2):
                roof(6.682,2.569,3.32,1.309,'Tile')
            with at(-sign*1.18,0,0,-sign*pi/2):arcade(0,0,0,6.328,3,2.955)
            arcade(0,-3.136,0,2.328,1,2.955)
    well(0,-2.192,.859)
    with at(-3.743,2.282):
        block(2.771,2.828,7.486)
        windows(2.771,2.828,5.798,1,1,'arch',True,1.377,1.176)
        spire(0,0,7.488,3.05,2.117,'Tile')
        cross(0,0,9.6,.883)
    for s in [-1,1]:window(s*2.295,.36,1.221,.781,1.641,'glass')
West='GreyKeep'
def cathedral():
    block(6.387,11.438,8.619)
    with at(a=pi/2):roof(11.438,6.387,8.627,3.62,'Slate')
    for sign in [-1,1]:
        with at(sign*4.099,.637):
            block(2.461,9.8,4.653)
            with at(0,0,4.633,pi/2):roof(9.811,2.469,0,1.69,'Slate')
            with at(sign*1.227,0,0,sign*pi/2):
                for a in distributed(9.81,4):window(a,0,1.105,1.047,2.715,'glass')
                for a in distributed(9.73,5):
                    box(West,a,-.306,0,.521,.674,4.492)
                    box('Marble',a,-.311,4.441,.595,.736,.193)
                    beam('Marble',(a,-.431,4.621),(a,2.211,7.459),.274,.451)
        with at(sign*3.768,-4.333):
            block(2.597,3.576,10.216)
            for h in [4.328,7.352,9.93]:band(2.597,3.576,h)
            for h in [1.674,4.995,7.982]:windows(2.597,3.576,h,1,2,'glass',True,1.735,.827)
            spire(0,0,10.327,3.583,4.626)
            cross(0,0,14.957,1.11)
    door(0,-5.727,0,2.483,3.765,True)
    for r,k in [(1.645,'Marble'),(1.467,'Lead'),(1.376,'Glass')]:
        poly(k,[(r*cos(tau*j/32),6.554+r*sin(tau*j/32)) for j in range(32)],-5.819-(1.7-r)*.391,.181)
    for j in range(12):
        t=tau*j/12
        beam('Marble',(0,-6.064,6.554),(1.404*cos(t),-6.064,6.554+1.404*sin(t)),.062)
    cross(0,-5.768,12.256,1.858)
    for s in [-1,1]:banner(1.957*s,-5.992,1.16,.619,2.902)
    stairs(0,-5.892,0,4.32,.34,3)
def rangehouse():
    with at(-2.39,1.242):
        squareTower(0,0,3.484,4.46,5.952,'battlement' if st.E else 'Slate')
        door(0,-2.24,0,1.151,2.312)
        banner(0,-2.402,3.011,1.237,2.447)
    with at(1.667,1.954):
        block(5.602,3.031,3.276,'Adobe' if st.E else 'Plaster',False)
        if st.E:
            parapet(5.602,3.031,3.276,False)
            shade(0,-1.525,3.119,5.51,1.375,'Green')
        else:
            timber(5.602,3.031,.48,2.773)
            roof(5.602,3.031,3.281,1.552,'Tile','Plaster')
            lean(0,-1.528,3.138,5.232,1.282,'Boards')
        for x in [-1.778,0,1.778]:window(x,-1.521,.918,.663,1.17,'arch')
        windows(5.602,3.031,1.181,3,1,'slit',False)
    for j in range(3):target(-.286+2.027*j,-2.263-.34*(j%2),.094-j*.093)
    stock(-3.764,-2.358,True)
    fence(4.78,-1.48,5.14,pi/2)
def signalgate():
    for s in [-1,1]:
        drum(s*3.714,.19,0,1.955,7.932)
        flag(s*3.674,.33,8.267,1.095)
        banner(s*3.714,-1.932,3.503,1.32,3.421)
    block(4.836,3.353,6.079)
    door(0,-1.687,0,3.018,4.127,True,True)
    parapet(4.836,3.353,6.079)
    with at(0,.111,6.303):roof(3.973,2.81,0,1.357,'Slate')
    for s in [-1,1]:
        beam('Iron',(s*1.731,-1.811,3.484),(s*1.731,-5.674,.172),.044)
    box('Boards',0,-3.89,0,3.572,4.147,.122)
    for x in [-1.679,1.679]:box('Iron',x,-3.88,.12,.11,4.099,.043)


# Character, building, paving width, length, center Y and function
crusaders=[
 ('King','RoyalKeep',15.5,13.9,-1.21,royal),
 ('Knight','ChapterHouse',11.35,10.93,-1.24,chapter),
 ('Spearman','PikeBarracks',12.41,10.875,-1.476,garrison),
 ('Axeman','AxeSmithy',11.784,10.214,-1.776,smithy),
 ('Duke','DucalManor',12.661,10.069,-.71,manor),
 ('Baron','BaronsTower',11.843,10.617,-.443,towerhouse),
 ('Farmer','HarvestFarm',12.783,9.015,-.774,cottage),
 ('Villager','VillageBakehouse',12.463,9.635,-1.224,bakery),
 ('Monk','Monastery',12.636,11.672,-.583,monastery),
 ('Bishop','Cathedral',13.882,15.4,-.81,cathedral),
 ('Archer','FletchersRange',11.582,10.353,-.269,rangehouse),
 ('StandardBearer','BannerGate',13.275,10.874,-1.91,signalgate)]


def palace():
    block(12.41,8.446,5.232)
    windows(12.41,8.446,1.293,6,4,'grand',False,2.216,.964)
    for i in [-1,1]:
        with at(i*4.788,-4.412):
            block(3.735,3.446,6.523)
            for z in [1.26,4.106]:windows(3.735,3.446,z,2,2,'grand',True,1.695,.717)
            band(3.735,3.446,3.446,'Mosaic')
            band(3.735,3.446,6.42)
            dome(0,0,6.816,1.77,'Copper')
            banner(i*.063,-1.969,2.842,.77,1.94)
        drum(i*5.486,3.426,0,1.286,8.38,'dome',16)
    with at(0,0,5.215):
        block(7.806,6.512,3.858,'Plaster')
        windows(7.806,6.512,.908,5,4,'grand',True,2.311,.795)
        band(7.806,6.512,3.446,'Mosaic')
        parapet(7.806,6.512,3.849,False)
        dome(0,0,3.906,3.094,'Copper')
    door(0,-4.226,0,2.44,3.882,True)
    arcade(0,-6.092,0,5.525,3,4.195)
    box('Marble',0,-5.282,4.588,5.712,2.318,.391)
    box('Mosaic',0,-5.282,4.965,5.87,2.567,.467)
    box('Marble',0,-5.282,5.417,6.173,2.61,.203)
    stairs(0,-6.176,0,5.818,.262,3)
    for s in [-1,1]:jar(s*3.924,-6.924,0,1.449,'Teal')
def emirfort():
    block(8.868,6.642,7.234)
    parapet(8.868,6.642,7.218)
    drum(4.367,-2.913,0,1.857,8.981)
    drum(-4.417,-2.84,0,1.894,8.978)
    windows(8.868,6.642,4.639,4,3,'grand',False,1.815,.921)
    windows(8.868,6.642,1.334,4,3,'slit',False)
    door(0,-3.328,0,2.234,3.298,True)
    screen(0,-3.867,4.622,4.533,1.841)
    for s in [-1,1]:
        box('Oak',s*2.237,-3.665,4.585,.124,.822,1.99)
        banner(s*4.384,-4.791,4.145,1.424,3.195,'Blue')
    for t in [4.391,6.587]:box('Boards',0,-3.756,t,4.996,1.119,.194)
    for x in [-2.1,2.1]:beam('Oak',(x,-3.328,3.65),(x,-4.189,4.442),.153)
    with at(0,.948,7.295):
        block(5.483,3.786,2.946,'Adobe')
        windows(5.483,3.786,.952,3,2,'arch')
        parapet(5.483,3.786,2.936,False)
        flag(-1.379,0,3.024)
def diwan():
    block(8.162,5.272,6.694,'Adobe')
    band(8.162,5.272,3.233,'Mosaic')
    windows(8.162,5.272,1.047,4,3,'arch',False,1.818,.873)
    windows(8.162,5.272,4.197,4,3,'grand',False,1.711,.849)
    parapet(8.162,5.272,6.667,False)
    for s in [-1,1]:
        screen(s*2.51,-2.92,4.104,2.041,1.662)
        box('Oak',s*2.51,-2.806,3.938,2.276,.809,.187)
        box('Oak',s*2.51,-2.81,5.769,2.348,.849,.207)
        window(s*2.588,-2.644,1.015,.863,1.582,'grand')
        jar(s*3.118,-4.808,0,1.076)
    door(0,-2.645,0,1.786,2.741,True)
    arcade(0,-4.735,0,7.168,3,3.318)
    box('IvoryAshlar',0,-3.841,3.716,7.701,2.622,.244)
    box('Mosaic',0,-4.925,3.914,7.734,.35,.517)
    box('Marble',0,-4.927,4.413,7.878,.396,.111)
    banner(0,-5.183,2.236,1.085,2.338,'Ochre')
    with at(-1.926,.536,6.82):
        block(2.785,2.633,2.699)
        windows(2.785,2.633,.74,2,2,'arch',True,1.5,.56)
        dome(0,0,2.718,1.296,'Sandstone')
def stables():
    with at(0,.79):
        block(10.156,4.994,3.677,'Adobe')
        parapet(10.156,4.994,3.659,False)
        for x in [-3.33,0,3.33]:
            arch('Black',x,-2.505,0,2.44,3.216,.154)
            box('Boards',x,-2.663,0,2.426,1.04e-1,1.283)
            for z in [.086,1.127]:box('Oak',x,-2.744,z,2.567,.13,.155)
            beam('Oak',(x-1.175,-2.773,.171),(x+1.176,-2.773,1.153),.123)
        windows(10.156,4.994,1.236,5,2,'slit',False)
    lean(0,-1.733,3.648,10.112,2.011,'Tile')
    with at(-3.352,1.018,3.65):
        block(3.796,3.423,2.952)
        parapet(3.796,3.423,2.932)
        banner(0,-1.929,.419,1.22,2.518)
    stock(3.68,-4.389,True);trough(-3.298,-4.658,2.663)
    barrel(5.321,-1.898)
    fence(-5.79,-.655,6.71,pi/2)
    fence(5.855,-.106,6.097,pi/2)
def arsenal():
    block(8.992,5.136,4.219,'Brick')
    band(8.992,5.136,3.876)
    parapet(8.992,5.136,4.216)
    squareTower(-3.536,1.726,3.878,3.51,7.457)
    door(-2.569,-2.573,0,1.85,3.081,True)
    windows(8.992,5.136,1.2,4,3,'slit',False)
    shade(1.95,-2.69,3.749,5.161,2.413,'Red')
    forge(2.644,-3.152)
    chimney(2.664,-2.328,2.759,3.993)
    rack(-.498,-4.188,True)
    rack(-4.066,-4.013,True)
    barrel(4.771,-2.834)
    banner(-3.532,-.367,4.186,1.391,2.825,'Red')
def irrigation():
    with at(-1.678,1.066):
        block(6.774,4.851,3.252,'Adobe',False)
        parapet(6.774,4.851,3.231,False)
        windows(6.774,4.851,.882,3,2,'arch',False,1.574,.686)
        door(-1.147,-2.429,0,1.391,2.354)
        window(1.921,-2.43,1.191,.808,1.249)
        shade(-.653,-2.54,3.088,4.39,1.683,'Ochre')
        for x in distributed(6.37,11):box('Oak',x,-2.538,2.875,.158,.512,.149)
        with at(-1.751,1.015,3.297):
            block(2.383,2.261,1.953,'Adobe',False)
            parapet(2.383,2.261,1.928,False)
            windows(2.383,2.261,.686,2,2,'slit',height=.8)
    trough(3.527,-1.678,4.368)
    with at(3.537,-1.646,2.276):
        for t in [-.273,.273]:
            for j in range(24):
                def p(k,r):return (cos(k*tau/24)*r,t,sin(k*tau/24)*r)
                beam('Oak',p(j,1.995),p(j+1,1.995),.142)
                beam('Boards',p(j,1.673),p(j+1,1.673),.124)
                if j%2==0:beam('Oak',(0,t,0),p(j,1.939),.109)
                if t>0:beam('Boards',p(j,1.822),V(p(j,1.822))-V((0,.565,0)),.103,.351)
        beam('Oak',(0,-.78,0),(0,3.25,0),.328)
        for x in [-.624,.624]:beam('Oak',(x,-.578,-2.274),(0,-.578,.06),.167)
    box('Fieldstone',3.536,.525,0,1.732,2.481,2.321)
    box('Oak',2.699,.55,2.313,3.727,.722,.317)
    stock(-.26,-3.285,True);jar(-4.466,-2.038)
def fountain():
    with at(0,1.04):
        block(5.604,4.529,4.116,'Plaster')
        band(5.604,4.529,3.806,'Mosaic')
        dome(0,0,4.163,2.134,'Copper')
        for a in [-1.77,0,1.77]:
            arch('Mosaic',a,-2.272,.672,1.251,2.49,.157,True,'GreyKeep')
            box('Gold',a,-2.541,1.443,.145,.526,.145)
            cyl('Water',a,-2.768,.536,.037,.974,8)
        trough(0,-2.878,5.393)
        windows(5.604,4.529,1.397,3,2,'grand',False,1.656,.894)
        for s in [-1,1]:
            for j in range(3):jar(s*(3.287+.438*(j%2)),-2.234+j*.818,0,1.054+j*.144,'Jar' if j!=1 else 'Teal')
        shade(0,-2.45,3.897,5.635,1.811,'Teal')
    well(-2.542,-3.438,.971)
    jar(2.686,-3.392,0,1.1);jar(3.295,-3.886,0,.722)
def library():
    block(8.276,5.61,5.913,'Plaster')
    band(8.276,5.61,3.126,'Mosaic')
    windows(8.276,5.61,3.915,5,3,'grand',True,1.496,.678)
    windows(8.276,5.61,1.12,5,3,'arch',False)
    roof(8.276,5.61,5.927,1.67,'Tile')
    door(-2.46,-2.81,0,1.61,2.618)
    screen(1.479,-2.893,1.038,3.39,1.664)
    awning_stall(1.53,-2.969,0,'Teal',True)
    with at(-3.95,1.389):
        block(2.731,2.914,7.116)
        band(2.731,2.914,6.948)
        windows(2.731,2.914,4.641,2,2,'grand',True,1.756,.562)
        dome(0,0,7.351,1.347,'Sandstone')
    jar(-3.788,-3.41);jar(-1.074,-3.41)


def mosque():
    with at(0,1.868):
        block(10.416,7.044,6.419,'IvoryAshlar')
        windows(10.416,7.044,1.467,6,4,'grand',False,2.276,.962)
        windows(10.416,7.044,4.371,7,5,'arch',True,1.441,.762)
        for z in [3.739,6.159]:band(10.416,7.044,z,'Mosaic')
        dome(0,0,6.524,3.421,'Sandstone',3.536)
        for a in [-3.668,3.668]:
            dome(a,0,6.514,1.338)
            door(a,-3.533,0,1.241,2.599)
        door(0,-3.528,0,2.026,3.335,True)
    arcade(0,-4.019,0,10.295,5,3.379)
    box('Sandstone',0,-2.967,3.782,10.687,2.895,.353)
    box('Mosaic',0,-4.33,4.102,10.77,.279,.294)
    box('Marble',0,-4.354,4.395,10.894,.287,.106)
    for a in distributed(10.295,5):dome(a,-2.983,4.161,.944,'Sandstone',.709)
    with at(-5.433,-.535):
        block(2.041,2.129,6.71)
        band(2.041,2.129,6.467)
        cyl('IvoryAshlar',0,0,6.79,1.078,4.161,12,.914)
        for z in [7.101,8.96,10.5]:cyl('Mosaic',0,0,z,1.09-(z-7.09)*.042,.259,24)
        lathe('Sandstone',0,0,10.767,[(0,.937),(.52,1.31),(.641,1.446),(.8,1.447)],24)
        for j in range(12):
            with at(a=j*tau/12):box('Marble',0,-1.294,11.554,.691,.138,.584)
        cyl('Plaster',0,0,11.49,.821,2.422,16)
        for j in range(8):
            with at(a=(j+.5)*tau/8):window(0,-.806,12.274,.309,.988)
        dome(0,0,13.81,.91)
    well(0,-5.996,1.107)
def watch():
    block(6.219,5.186,5.114)
    door(0,-2.598,0,2.169,3.383,True)
    windows(6.219,5.186,1.81,3,2,'slit',False)
    for s in [-1,1]:
        banner(2.191*s,-2.756,1.642,1.133,3.037)
        drum(s*3.152,1.01,0,1.319,6.024)
    parapet(6.219,5.186,5.106)
    with at(0,.172,5.17):
        cyl('IvoryAshlar',0,0,0,2.428,5.128,8,2.122)
        for z in [1.173,4.346]:cyl('Mosaic',0,0,z,2.5-z*.061,.42,8)
        for i in range(8):
            with at(a=(i+.5)*tau/8):
                window(0,-2.119,2.005,.762,1.957,'grand')
        cyl('Sandstone',0,0,4.981,2.124,.589,8,2.616)
        cyl('Sandstone',0,0,5.569,2.758,.319,8)
        for j in range(8):
            with at(a=j*tau/8):column(2.07,0,5.884,2.635,.157)
        cyl('Sandstone',0,0,8.519,2.568,.213,8)
        dome(0,0,8.726,2.168,'Copper',1.681)
        flag(-1.793,-1.028,8.854,1.183)
    rack(-2.399,-3.284)
    stock(2.45,-3.451)
sultanate=[
 ('Sultan','EmeraldPalace',15.923,14.68,-1.357,palace),
 ('Faris','FarisStables',13.068,10.892,-1.032,stables),
 ('Spearguard','CitadelBarracks',12.603,11.072,-1.318,garrison),
 ('AxeGuard','PalaceArsenal',12.246,11.43,-1.096,arsenal),
 ('Emir','EmirsFort',14.743,12.257,-.878,emirfort),
 ('Wali','GovernorsDiwan',10.904,11.182,-1.324,diwan),
 ('Grower','WaterwheelFarm',13.439,10.754,-.184,irrigation),
 ('Weaver','FountainHouse',10.36,10.625,-.495,fountain),
 ('Scribe','ManuscriptLibrary',12.201,10.512,-1.115,library),
 ('Qadi','MosqueCourt',15.463,15.031,-.854,mosque),
 ('Bowman','BowyersYard',11.582,10.353,-.269,rangehouse),
 ('AlamBearer','SignalTower',11.487,10.259,-1.139,watch)]

