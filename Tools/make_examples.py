#!/usr/bin/env python3
"""Regenerate clearly synthetic in-app examples; no research data is bundled."""
from pathlib import Path
from PIL import Image, ImageDraw
from reportlab.pdfgen import canvas
import json, subprocess

examples=Path(__file__).resolve().parent.parent/'Examples'
def stamp(minute):
    return f'2026-01-05T12:{minute:02d}:00Z'
def w(i,name,assignment,status,events):
    return {'id':f'demo-worker-{i}','name':name,'assignment':assignment,'model':'Demo model','effort':'Sample only','status':status,'updatedAt':stamp(40+i),'milestones':events}
def milestone(i,title,body,kind,artifacts=()):
    return {'id':f'demo-milestone-{i}','title':title,'body':body,'at':stamp(28+i),'kind':kind,'artifacts':[{'id':a,'title':t,'kind':k} for a,t,k in artifacts]}
demo={
 'schemaVersion':1,'scope':'dot-swarm','origin':'sample','generatedAt':stamp(47),
 'swarms':[{'id':'demo-swarm','title':'Sample swarm: community event','summary':'Fictional example illustrating the tracker. Nothing here is an actual Dot update.',
 'workers':[
    w(1,'Venue review','Compare accessible venue layouts.','running',[milestone(1,'Layout sketch ready','Synthetic preview for the image viewer.','deliverable',[('demo-image','Demo layout image','image')])]),
    w(2,'Schedule review','Check the order of the proposed program.','completed',[milestone(2,'Sequence preview ready','A short, synthetic animation shows three milestones.','deliverable',[('demo-video','Demo milestone animation','video')])]),
    w(3,'Budget review','Gather the example line items.','paused',[milestone(3,'One-page sample ready','A synthetic document for the PDF preview.','deliverable',[('demo-pdf','Demo report PDF','pdf')])]),
 ]}]
}
(examples/'SampleSwarm.json').write_text(json.dumps(demo,indent=2,ensure_ascii=False)+'\n')
canvas_file=examples/'DemoReport.pdf'
c=canvas.Canvas(str(canvas_file),pagesize=(480,620))
c.setFillColorRGB(.04,.13,.16); c.rect(0,0,480,620,fill=1,stroke=0)
c.setFillColorRGB(.48,.88,.80); c.setFont('Helvetica-Bold',16); c.drawString(35,568,'SAMPLE ARTIFACT')
c.setFillColorRGB(1,1,1); c.setFont('Helvetica-Bold',32); c.drawString(35,507,'Example budget check')
c.setFont('Helvetica',15)
for y,t in [(470,'This document is a built-in demo.'),(444,'No agent reports or personal data are included.'),(390,'1. Gather line items'),(362,'2. Check assumptions'),(334,'3. Send a milestone summary')]:
 c.drawString(35,y,t)
c.save()
im=Image.new('RGB',(720,520),'#0b202a')
d=ImageDraw.Draw(im)
d.rounded_rectangle((28,28,690,490),radius=24,outline='#7bdfcf',width=4)
d.text((54,57),'SAMPLE ARTIFACT / EXAMPLE LAYOUT', fill='#7bdfcf')
for bounds,label in [((75,115,305,268),'ENTRANCE'),((404,115,634,268),'SEATING'),((75,320,634,430),'MAIN ROOM')]:
 d.rounded_rectangle(bounds,radius=15,fill='#1b4149')
 d.text((bounds[0]+16,bounds[1]+18),label,fill='#dcece9')
im.save(examples/'DemoPreview.png')
ffmpeg = ['ffmpeg','-v','error','-y','-f','rawvideo','-pixel_format','rgb24','-video_size','480x360','-framerate','20','-i','-','-pix_fmt','yuv420p','-c:v','libx264','-movflags','+faststart',str(examples/'DemoAnimation.mp4')]
proc=subprocess.Popen(ffmpeg,stdin=subprocess.PIPE)
for i in range(100):
 im=Image.new('RGB',(480,360),'#0b202a'); d=ImageDraw.Draw(im)
 d.text((34,36),'SAMPLE ARTIFACT / MILESTONE STATUS',fill='#7bdfcf')
 for j,label in enumerate(['Plan','Review','Package']):
  y=95+j*65; w=min(1,max(0,(i-23*j)/20))
  d.text((36,y),label,fill='#eefaf8')
  d.rounded_rectangle((34,y+24,444,y+42),radius=8,fill='#254753')
  if w>0: d.rounded_rectangle((34,y+24,34+410*w,y+42),radius=8,fill='#7bdfcf')
 proc.stdin.write(im.tobytes())
proc.stdin.close()
if proc.wait(): raise SystemExit('Demo video encode failed')
