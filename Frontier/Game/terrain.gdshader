shader_type spatial;
render_mode cull_disabled;
uniform sampler2D meadow:source_color,repeat_enable,filter_linear_mipmap_anisotropic;
uniform sampler2D scrub:source_color,repeat_enable,filter_linear_mipmap_anisotropic;
uniform sampler2D path_tex:source_color,repeat_enable,filter_linear_mipmap_anisotropic;
uniform sampler2D sand:source_color,repeat_enable,filter_linear_mipmap_anisotropic;
uniform sampler2D cliff:source_color,repeat_enable,filter_linear_mipmap_anisotropic;
uniform sampler2D gravel:source_color,repeat_enable,filter_linear_mipmap_anisotropic;
varying vec3 world;
void vertex(){world=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;}
void fragment(){
 vec2 p=world.xz;
 vec3 a=texture(scrub,p*.188).rgb;
 vec3 b=texture(meadow,p*.17).rgb;
 vec3 c=texture(path_tex,p*.13).rgb;
 float breakup=texture(scrub,p*.032).g;
 float road=abs(p.x-2.35*sin(max(p.y+4.,0.)*.138));
 float dist=min(road,abs(p.y+15.)+.25*max(0.,abs(p.x)-26.));
 float dirt=1.-smoothstep(2.7,4.9,dist-1.6*breakup+.34*sin(p.y*2.));
 float arid=clamp(.43+.36*sin(.156*p.x+.049*p.y)+.29*cos(.278*p.y)+a.r*.54,0.,1.);
 vec3 plains=mix(b*.86,a*.92,arid);
 float bed=abs(p.x-31.0-1.8*sin(.11*p.y));
 plains=mix(plains,texture(sand,p*.137).rgb,.33*smoothstep(.69,1.,arid));
 plains=mix(plains,c*.96,dirt);
 plains=mix(texture(gravel,p*.33).rgb,plains,smoothstep(3.5,5.,bed));
 vec3 rock=texture(cliff,p*.079+world.y*.063).rgb;
 ALBEDO=mix(plains,rock,smoothstep(.88,4.9,world.y+breakup))*vec3(.91,.84,.72)*(.82+breakup*.28);
 ROUGHNESS=.93;
}
