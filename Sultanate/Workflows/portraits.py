"""Submit portrait texture crops to the same local ComfyUI instance."""
from generate import queue,prefix
from roster import heights,source
anchors=dict(zip(heights,[(468,240),(502,259),(475,261),(468,211),(455,195),(468,207),(472,174),(467,189),(485,195),(476,197),(456,260),(544,355)]))
if __name__=='__main__':
 g={}
 for i,(n,(x,y)) in enumerate(anchors.items()):
    def node(j,t,**kw):
        g[str(i*3+j)]={'class_type':t,'inputs':kw}
    node(1,'LoadImage',image='TLC_S_'+source(n)+'.png')
    node(2,'ImageCrop',image=[str(i*3+1),0],width=256,height=256,x=x-128,y=y-128)
    node(3,'SaveImage',images=[str(i*3+2),0],filename_prefix=prefix+'Portraits/'+n)
 queue(g,'Portraits')
