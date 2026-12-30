"""Check and publish real DevEco Previewer frames. Run from the project root."""
from pathlib import Path
from argparse import ArgumentParser
from hashlib import sha256
from zipfile import ZipFile, ZIP_DEFLATED
import json
from PIL import Image, ImageDraw, ImageFont, ImageStat, ImageChops

parser = ArgumentParser()
parser.add_argument('directory', type=Path)
parser.add_argument('--version', required=True)
opt = parser.parse_args()
base = opt.directory.resolve()
raw = base/'raw'
screens = base/'screens'
screens.mkdir(exist_ok=True)
frames, evidence = {}, {}
scenes = [('chat', '对话'), ('workspace', '工作区'), ('terminal', '终端')]
font = ImageFont.truetype('C:/Windows/Fonts/msyh.ttc', 20)
small = ImageFont.truetype('C:/Windows/Fonts/msyh.ttc', 16)

def load(key, location, size):
    with Image.open(location) as f:
        im = f.convert('RGB')
    assert im.size == size, (key, im.size)
    assert max(ImageStat.Stat(im).stddev) > 12, 'Blank frame: '+key
    dest = screens/(key+'.png')
    im.save(dest, optimize=True)
    frames[key] = im
    evidence[key] = {'size': list(size), 'sha256': sha256(dest.read_bytes()).hexdigest()}
    return im

def ink(im):
    return sum(im.convert('L').histogram()[:145])/(im.width*im.height)

def area(im, box):
    return im.crop(tuple(round((im.width if i%2==0 else im.height)*v) for i,v in enumerate(box)))

for device, size in [('phone',(1080,2340)), ('tablet',(2560,1600))]:
    for scene, _ in scenes:
        name = device+'-'+scene
        im=load(name,raw/(name+'-light.jpg'),size)
        body=area(im, (0.10 if device=='phone' else 0.32,0.13,0.92,0.68))
        density=ink(body)
        assert density>0.001, f'Empty page body: {name} ({density:.6f})'
        evidence[name]['bodyInkFraction']=round(density,5)
    assert len({evidence[device+'-'+s]['sha256'] for s,_ in scenes}) == 3
for key in ['history','history-back','draft-before','prepare','draft-return','new-draft','keep-draft','settings','settings-back']:
    load('phone-'+key,raw/('phone-'+key+'-light.jpg'),(1080,2340))
load('phone-dark',raw/'phone-chat-dark.jpg',(1080,2340))
load('tablet-narrow',base/'narrow/tablet-chat-light.jpg',(945,1560))
# Confirm secondary system Back actually reached the same workspace (not merely another rendered frame).
for name in ['history-back','settings-back']:
    diff=ImageChops.difference(area(frames['phone-workspace'],(.06,.14,.94,.72)),area(frames['phone-'+name],(.06,.14,.94,.72)))
    delta=sum(ImageStat.Stat(diff).mean)/3
    assert delta<2.0, (name, 'back target differs from workspace',delta)
    evidence['phone-'+name]['workspaceDifference']=round(delta,3)
# Compare the typed message, ignoring a blinking cursor/selection's last few pixels.
draft_box=(.065,.79,.85,.835)
before=area(frames['phone-draft-before'],draft_box).convert('L').point(lambda x: 255 if x<145 else 0)
placeholder=area(frames['phone-chat'],draft_box).convert('L').point(lambda x:255 if x<145 else 0)
assert ImageStat.Stat(ImageChops.difference(before,placeholder)).sum[0] > 40000, 'Draft was never entered'
for key in ['draft-return','keep-draft']:
    after=area(frames['phone-'+key],draft_box).convert('L').point(lambda x:255 if x<145 else 0)
    union=ImageStat.Stat(ImageChops.lighter(before,after)).sum[0]
    common=ImageStat.Stat(ImageChops.darker(before,after)).sum[0]
    iou=common/union if union else 0
    assert iou>0.80, (key,'Draft did not survive navigation / keep dialog',iou)
    evidence['phone-'+key]['draftTextMaskIoU']=round(iou,3)

paper='#F2F4F7'; colour='#1C2735'
def paste(board,key,xy,dim):
    x,y=xy;w,h=dim;board.paste(frames[key].resize((w,h),Image.Resampling.LANCZOS),(x,y));ImageDraw.Draw(board).rectangle((x-1,y-1,x+w,y+h),outline='#CDD3DB')
def title(board,pos,label,ft=font): ImageDraw.Draw(board).text(pos,label,font=ft,fill=colour)
phone=Image.new('RGB',(1130,835),paper);tablet=Image.new('RGB',(1130,1152),paper)
for i,(key,label) in enumerate(scenes):
    x=16+373*i;title(phone,(x,9),f'0{i+1}  '+label);paste(phone,'phone-'+key,(x,49),(350,758))
    x,y,w,h=(16,49,1098,686) if i==0 else ((16 if i==1 else 574),794,540,338)
    title(tablet,(x,y-40),f'0{i+1}  '+label);paste(tablet,'tablet-'+key,(x,y),(w,h))
compare=Image.new('RGB',(1290,677),paper);title(compare,(16,12),'手机 · 底部页签');title(compare,(340,12),'平板 · 常驻侧栏');paste(compare,'phone-chat',(16,51),(281,609));paste(compare,'tablet-chat',(340,51),(934,584))
journey=Image.new('RGB',(1236,674),paper)
for i,(key,label) in enumerate([('prepare','准备终端 · 草稿保留'),('draft-return','返回 · 草稿仍在'),('new-draft','新建 · 系统确认'),('history','历史 · 系统返回')]):
    x=10+i*308;title(journey,(x,10),label,small);paste(journey,'phone-'+key,(x,42),(281,609))
for name,im in [('phone-overview',phone),('tablet-overview',tablet),('phone-tablet',compare),('interaction-review',journey)]:im.save(base/(name+'.png'),optimize=True)
logfile=raw/'phone-chat-light.log'
log=logfile.read_text('utf8',errors='replace')
capability=next((line.split('AGWorkbench:')[-1].strip() for line in log.splitlines() if 'AGWorkbench: HDS core=' in line),'not reported')
result={'version':opt.version,'capture':'DevEco SDK Previewer; actual production entry with native input','profile':capability,'frames':evidence}
(base/'screenshots.json').write_text(json.dumps(result,ensure_ascii=False,indent=2),encoding='utf8')
archive=Path.cwd().parent/('Antigravity-Mobile-HarmonyOS-'+opt.version+'-previews.zip')
with ZipFile(archive,'w',ZIP_DEFLATED,compresslevel=5) as z:
    for file in sorted(screens.glob('*.png')): z.write(file,file.name)
    for name in ['phone-tablet.png','phone-overview.png','tablet-overview.png','interaction-review.png','screenshots.json']:z.write(base/name,name)
with ZipFile(archive) as z: assert z.testzip() is None
print(json.dumps({'version':opt.version,'frames':len(evidence),'profile':capability,'zip':str(archive.resolve()),'bytes':archive.stat().st_size,'draftIoU':evidence['phone-draft-return']['draftTextMaskIoU'],'keepIoU':evidence['phone-keep-draft']['draftTextMaskIoU']},ensure_ascii=False))
