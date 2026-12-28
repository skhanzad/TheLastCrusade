"""Weights around the hands, fabrics and props on each individual scan."""
import numpy as np
owners={'Filigree grip':'Hand.R'}
def grips(n,x,y,z,island,body,boots,hold):
    if n=='Faris':
        shield=island(y<1110,[280,930,290])
        body((y<910)&~shield&(x>-273))
        hold(((x<-333)&(z>74))|((x<-275)&(y<965)&(y>780)&(z>-159)))
        hold(shield|((x>69)&(y>1020)&(y<1282)&(z>np.maximum(123,416-.61*x))),'Hand.L')
    if n=='Spearguard':
        body(y<804)
        hold((x<-393)&(z>174))
    if n=='AxeGuard':
        body(y<796)
        hold(((x<-366)&(z>238))|((y>1480)&(x<-286)&(z>245)))
    if n=='Sultan':
        sword=island(y<968,[0,526,262])
        body((y<943)&~sword)
        for point in ([-219,65,183],[171,65,71]):
            boots(island(y<118,point))
        hold(sword|((abs(x)<92)&(y>947)&(y<1149)&(z>293)))

    if n=='Emir':
        body(y<763)
        hold((x>204)&(z>18)&(y>955)&(y<1284)&(((x-322)/136)**2+((y-1105)/172)**2<1),'Hand.L',.14)
    if n=='Wali':
        arm=island(y<1090,[-388,421,462])
        body(~arm&(y<911))
        hold(arm&((y<809)|(z>65)))

    if n=='Grower':
        body(y<775)
        hold(((x<-371)&(z>132))|((x<-196)&(y>1441)&(z>110)))
    if n=='Weaver':
        jug=island((z>191)&(y>735),[-9,873,365])
        body((y<861)&~jug)
        hold(jug&(x>-169)&(z>201),'Hand.R',.19)
        for point in ([-129,61,83],[170,62,145]):
            boots(island(y<109,point))
    if n=='Scribe':
        body(y<841)
        hold((x>-75)&(x<143)&(z>206)&(y>947)&(y<1250),'Hand.R',.13)
        for point in ([-111,67,81],[155,63,18]):
            boots(island(y<247,point))
    if n=='Qadi':
        body(y<761)
        hold(island(z>172,[-418,610,262]))
        hold((x>-76)&(x<124)&(z>184)&(y>1010)&(y<1312),'Hand.L',.12)
    if n=='Bowman':
        low=island((x>247)&(y<1001),[297,332,-113])
        high=island((x>228)&(y>1127),[293,1900,-62])
        body(y<735)
        shafts=(x<-147)&(y>1446)&(z<-53)
        hold(((z<-141)&(y>786)&(x<201))|shafts,'UpperChest')
        hold(low|high|((x>351)&(z>210))|((z>184)&(x>233)&(y>1047)&(y<1117)),'Hand.L')
    if n=='AlamBearer':
        body(y<769)
        hold(((x<-349)&(z>191))|((x<-257)&(y>1108)&(z>76))|((y>1550)&(x<-215)))
