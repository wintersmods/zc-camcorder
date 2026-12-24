# Renders the app's own shaders on a drawn test picture. Usage: python3 tests/view_looks.py, from the main folder.
# Needs moderngl, numpy, pillow, glslang-tools and spirv-cross. Writes looks.png.
import subprocess,re,sys,os,struct,numpy as np
from PIL import Image,ImageDraw,ImageFont
src=open('apps/lua/ZCCamcorder/looks.lua').read()
bodies=re.findall(r'shader = \[\[(.*?)\]\]',src,re.S)
names=['camera','columns','playback','dash']
decl={'dash':'float2 gTexel;float gTime;float gAspect;float gBend;float gFringe;float gSharpen;float gSquares;float gGlass;float gNoise;float gDark;float gSoft;float gWobble;','camera':'float2 gFrom;float2 gSize;float2 gTexel;float gBlur;float gGain;float gContrast;float gLift;float gSaturation;float3 gTint;',
'columns':'float gPad;','playback':'float2 gTexel;float gLines;float gTime;float gColour;float gNoise;float gTape;float gSmear;float gSharpen;float gCut;'}
os.makedirs('shaders',exist_ok=True)
glsl={}
for n,b in zip(names,bodies):
    h='Texture2D txInput:register(t0);Texture2D txLights:register(t1);SamplerState samLinearSimple:register(s0);cbuffer cb:register(b0){'+decl[n]+'}\nstruct PS_IN{float4 PosH:SV_POSITION;float2 Tex:TEXCOORD0;};\n'+b.replace('float4 main(PS_IN pin)','float4 main(PS_IN pin):SV_TARGET')
    open(f'shaders/{n}.frag','w').write(h)
    r=subprocess.run(['glslangValidator','-D','-V','-S','frag','-e','main','-o',f'shaders/{n}.spv',f'shaders/{n}.frag'],capture_output=True,text=True)
    if r.returncode: print(r.stdout); sys.exit(1)
    r=subprocess.run(['spirv-cross',f'shaders/{n}.spv','--version','330','--no-420pack-extension','--combined-samplers-inherit-bindings'],capture_output=True,text=True)
    if r.returncode: print(r.stderr); sys.exit(1)
    glsl[n]=r.stdout
print('shaders compile')
import moderngl
ctx=moderngl.create_standalone_context(backend='egl')
def run(n,texs,vals,size):
    g=glsl[n]; vin=re.search(r'in vec2 (\w+);',g).group(1)
    prog=ctx.program(vertex_shader=f'#version 330\nin vec2 p;out vec2 {vin};void main(){{{vin}=p*0.5+0.5;gl_Position=vec4(p,0,1);}}',fragment_shader=g)
    for k in prog:
        m=prog[k]
        if isinstance(m,moderngl.Uniform):
            if 'txInput' in k: m.value=0
            elif 'txLights' in k: m.value=1
    for k in prog:
        m=prog[k]
        if isinstance(m,moderngl.UniformBlock):
            # std140 packing in declared order
            data=b''
            for t,nm in re.findall(r'(float\d?) (\w+);',decl[n]):
                c=int(t[5:] or 1); 
                al={1:4,2:8,3:16}[c]
                data+=b'\0'*((-len(data))%al)
                if c>1 and len(data)%16+4*c>16: data+=b'\0'*(16-len(data)%16)
                v=vals.get(nm,0); v=v if isinstance(v,(tuple,list)) else (v,)
                data+=struct.pack('%df'%c,*v)
            data+=b'\0'*(256-len(data)); ub=ctx.buffer(data); ub.bind_to_uniform_block(m.binding)
    fb=ctx.framebuffer([ctx.texture(size,4)]); fb.use()
    for i,t in enumerate(texs): t.filter=(moderngl.LINEAR,moderngl.LINEAR); t.repeat_x=t.repeat_y=False; t.use(i)
    vb=ctx.buffer(np.array([-1,-1,3,-1,-1,3],'f4').tobytes())
    ctx.simple_vertex_array(prog,vb,'p').render(moderngl.TRIANGLES)
    return fb.color_attachments[0]
def tex(im): return ctx.texture(im.size,4,im.convert('RGBA').tobytes())
def img(t): return Image.frombytes('RGBA',t.size,t.read()).convert('RGB')
# a dusk road with a car, headlights and signs
W,H=1920,1080
im=Image.new('RGB',(W,H)); d=ImageDraw.Draw(im)
for y in range(H//2): d.line([(0,y),(W,y)],fill=(40+y//8,60+y//7,110+y//9))
d.rectangle([0,H//2,W,H],fill=(48,50,54)); d.polygon([(900,540),(1020,540),(1700,1080),(200,1080)],fill=(78,78,82))
d.polygon([(0,540),(500,380),(900,540)],fill=(25,60,32)); d.polygon([(1020,540),(1500,350),(1920,540)],fill=(30,70,35))
for i in range(6): d.rectangle([955-i*2,560+i*90,965+i*2,600+i*90],fill=(230,230,225))
for x in range(0,W,60): d.rectangle([x,585,x+50,625],fill=(190,192,196))
d.rounded_rectangle([700,640,1250,840],40,fill=(185,20,25)); d.polygon([(800,645),(870,560),(1090,560),(1160,645)],fill=(20,24,32))
for x in(760,1190): d.ellipse([x-38,690,x+38,766],fill=(255,255,250))
d.rectangle([900,780,1050,820],fill=(240,240,235)); 
base=im
fp='/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf'
def look(i):
    s=src[src.index("{ id = '"+i):]; s=s[:s.index('} }' if False else '\n  { id') if '\n  { id' in s else len(s)]
    def g(k,dv): 
        m=re.search(k+r' = (?:rgb\(([^)]*)\)|([\d.]+))',s); 
        return dv if not m else tuple(map(float,m.group(1).split(','))) if m.group(1) else float(m.group(2))
    return g
def make(i,size,time,cut=0,blur=0):
    g=look(i); L=g('lines',480); L=int(L if size[0]>size[1] else L*16/9+.5); s=(int(L*size[0]/size[1]+.5),L)
    wide=(W/H)/(size[0]/size[1]); gs=(min(1,1/wide),min(1,wide)); gf=((1-gs[0])/2,(1-gs[1])/2)
    sm=run('camera',[tex(base)],dict(gFrom=gf,gSize=gs,gTexel=(gs[0]/s[0],gs[1]/s[1]),gBlur=blur,gGain=g('gain',1),gContrast=g('contrast',1),gLift=g('lift',0),gSaturation=g('saturation',1),gTint=g('tint',(1,1,1))),s)
    li=run('columns',[sm],{},(s[0]//2,4))
    p=img(sm); u=min(s); f=ImageFont.truetype(fp,int(u*.052)); dd=ImageDraw.Draw(p); m=u*.075
    dd.text((m,s[1]-m-u*.052*2.4),'PM  5:42\nOCT. 1 1997',font=f,fill=(255,255,255)); 
    return img(run('playback',[tex(p),li],dict(gTexel=(1/s[0],1/s[1]),gLines=L,gTime=time,gColour=g('colour',0),gNoise=g('noise',0),gTape=g('tape',0),gSmear=g('smear',0),gSharpen=g('sharpen',0),gCut=cut),size))
def dashcam(size,name='dashcam',W0=1600,H0=900):
    L=re.search(r"looks\."+name+r" = \{(.*?)\n?  ?wobble = ([\d.]+)",src,re.S); g=lambda k:float(re.search(r'\b'+k+r' = (-?[\d.]+)',L[0])[1])
    s=(W0,H0)
    sm=run('camera',[tex(base)],dict(gFrom=(0,0),gSize=(1,1),gTexel=(1/s[0],1/s[1]),gBlur=0,gGain=g('gain'),gContrast=g('contrast'),gLift=g('lift'),gSaturation=g('saturation'),gTint=tuple(map(float,re.search(r'rgb\((.*?)\)',L[0])[1].split(',')))),s)
    return img(run('dash',[sm],dict(gTexel=(1/s[0],1/s[1]),gTime=3,gAspect=s[0]/s[1],**{'g'+k.capitalize():g(k) for k in ('bend','fringe','sharpen','squares','glass','noise','dark','soft','wobble')}),size))
out=Image.new('RGB',(1920,2160)); out.paste(dashcam((1920,1080)).resize((960,540),Image.LANCZOS),(0,1620)); out.paste(dashcam((1920,1080),'helmet',1067,600).resize((960,540),Image.LANCZOS),(960,1620))
for k,(i,t,c,b) in enumerate([('tape',21.3,0,0),('tape',26.31,.8,.3),('digicam',21,0,0),('night',22,0,0)]):
    out.paste(make(i,(1920,1080),t,c,b).resize((960,540),Image.LANCZOS),((k%2)*960,(k//2)*540))
base=im.copy(); ImageDraw.Draw(base).rectangle([0,0,W,370],fill=(255,255,255)); out.paste(make('tape',(1920,1080),21.3).resize((960,540)),(0,1080)); base=im
v=make('tape',(1080,1920),23); out.paste(v.resize((304,540),Image.LANCZOS),(980,1080)); out.save('looks.png')
