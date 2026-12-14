"""Render two classroom plates. Coordinates are in a 1600 x 900 viewBox."""
from pathlib import Path
from html import escape
from base64 import b64encode
import re
from diagrams import Diagram, setdiagram
from diagrams.aws.devtools import Codebuild, Codepipeline, Codedeploy
from diagrams.aws.network import InternetGateway, ElbApplicationLoadBalancer as ALB
from diagrams.aws.management import Cloudwatch
from diagrams.aws.compute import EC2
from diagrams.aws.storage import S3
from diagrams.aws.security import IAM, KMS
from diagrams.aws.integration import SNS
from diagrams.onprem.vcs import Github
from diagrams.onprem.iac import Terraform
import cairosvg

out = Path(__file__).resolve().parents[1] / 'images'
out.mkdir(exist_ok=True)
navy, muted = '#102a43', '#38536b'
blue, green, orange, purple, red, gray = '#1260bc','#008356','#ce6200','#7942b7','#ca3344','#627588'
parts = []
add = parts.append

def box(x,y,w,h,fill='#f5f8fc',stroke='#ccd9e6',dash='none'):
    add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="12" fill="{fill}" stroke="{stroke}" stroke-width="1.6" stroke-dasharray="{dash}"/>')

def label(x,y,s,size=18,color=muted,bold=False):
    add(f'<text x="{x}" y="{y}" font-family="DejaVu Sans" font-size="{size}" font-weight="{700 if bold else 400}" fill="{color}">{escape(s)}</text>')

def arrow(x,y,X,Y,c=blue):
    dash = {red:'9 6',purple:'9 6',gray:'2 5'}.get(c,'none')
    add(f'<path d="M{x} {y} L{X} {Y}" stroke="{c}" stroke-width="3" stroke-dasharray="{dash}"/>')
    dx,dy = (1 if X>x else -1,0) if x!=X else (0,1 if Y>y else -1)
    add(f'<path d="M{X} {Y} l{-11*dx+6*dy} {-11*dy+6*dx} l{-12*dy} {-12*dx}Z" fill="{c}"/>')

def service(cls,x,y,title,*lines):
    # Graphviz renders the Diagrams service node. Embed its image for offline SVG use.
    d=Diagram(show=False,graph_attr={'pad':'0','margin':'0'})
    setdiagram(d)
    cls('',height='.75',width='.75',fixedsize='true')
    svg=d.dot.pipe(format='svg').decode()
    img=re.search(r'<image .*?/>',svg).group()
    path=re.search(r'href="([^"]+)"',img)[1]
    uri='data:image/png;base64,'+b64encode(Path(path).read_bytes()).decode()
    add(f'<g transform="translate({x} {y+54})">'+img.replace(path,uri)+'</g>')
    label(x+68,y+21,title,20,navy,True)
    for i,line in enumerate(lines):
        label(x+68,y+47+i*24,line,17)

def start(num,title):
    parts.clear()
    add('<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="1600" height="900" viewBox="0 0 1600 900"><rect width="1600" height="900" fill="white"/>')
    label(36,34,'RELEASEGUARD   /   UC03      +      CAMPUS EVENTS',16,blue,True)
    label(36,80,title,36,navy,True)
    label(1250,70,'AWS   /   ap-south-1   •   '+num,20,muted,True)

def finish(name):
    for x,c,s in zip([40,260,508,730,1030,1290],[green,blue,orange,purple,red,gray],['Traffic','Release control','Artifacts','Terraform','Rollback','Monitoring']):
        arrow(x,865,x+47,865,c)
        label(x+58,871,s)
    add('</svg>')
    svg='\n'.join(parts)
    (out/(name+'.svg')).write_text(svg,encoding='utf8')
    cairosvg.svg2png(bytestring=svg.encode(),write_to=str(out/(name+'.png')),scale=2)

start('01','CampusEvents  /  Release architecture')
box(30,110,272,203)
service(Github,48,138,'Developer','PC → GitHub')
label(48,224,'Vibhu2155/',19,navy,True)
label(48,250,'releaseguard-uc03',19,navy,True)
label(48,285,'main  •  push event')
box(335,110,1235,203,'#eef6ff')
service(Codepipeline,355,123,'AWS Cloud   /   CodePipeline   •   releaseguard-pipeline','Automatic change detection when enabled')
arrow(302,222,352,222)
label(357,229,'01   Source',20,blue,True)
label(357,260,'CodeConnections')
arrow(525,222,576,222)
service(Codebuild,585,202,'02   Build','releaseguard-build')
arrow(845,222,890,222)
label(900,229,'03   ProductionApproval',19,blue,True)
label(900,260,'Manual sign-off required')
arrow(1168,222,1210,222)
service(Codedeploy,1220,202,'04   Deploy','releaseguard-app','Group: releaseguard-prod')
label(357,298,'Node.js tests   /   npm audit   /   Trivy vulnerabilities + secrets   /   AppSpec validation   /   ZIP packaging',17)
box(30,342,1000,100)
service(S3,47,363,'S3   /   Versioned ZIP artifacts','releaseguard-artifacts-398915901504')
service(KMS,514,363,'KMS   /   AWS-managed alias/aws/s3','Observed SSE-KMS   •   Default SSE-S3')
arrow(670,313,670,342,orange)
arrow(997,342,997,313,orange)
label(803,335,'Pipeline reads ZIP',15,orange)
box(30,462,1000,363,'#f3faf8','#92cabc')
label(48,493,'VPC   /   10.0.0.0/16     •     Mumbai     /     Public routes via Internet Gateway',19,navy,True)
service(InternetGateway,49,515,'Internet Gateway','Users  •  0.0.0.0/0 route')
arrow(340,543,386,543,green)
service(ALB,395,515,'releaseguard-alb','HTTP :80  •  both AZs')
arrow(656,543,695,543,green)
label(705,536,'releaseguard-tg',20,navy,True)
label(705,562,'Shared  •  GET /health')
label(50,606,'ALB security group → EC2 security group only   /   HTTP :8080',17)
arrow(808,574,808,626,green)
for i in range(2):
    x=48+486*i
    box(x,626,463,150,'white')
    label(x+15,653,f'Public subnet   /   ap-south-1{"ab"[i]}   •   10.0.{i+1}.0/24',17,navy,True)
    service(EC2,x+14,690,'Blue ASG','V2.0.0')
    box(x+219,670,231,94,'#eefbf0',green,'6 4')
    service(EC2,x+230,690,'Green ASG','Temporary')
label(48,808,'Each fleet   /   2 × t3.micro   •   Amazon Linux 2023   •   Node.js 22   •   Only healthy registered targets',17)
box(1060,342,510,483)
arrow(1300,313,1300,342)
label(1078,373,'CodeDeploy   /   Fleet lifecycle',21,navy,True)
label(1078,402,'Copy serving ASG with EC2 launch template')
label(1078,428,'Install revision → validate → switch registration')
arrow(1060,476,1030,476,red)
label(1078,482,'Failure or alarm stop → restore prior fleet',18,red,True)
service(Cloudwatch,1078,506,'CloudWatch Logs + alarms','No healthy targets   /   Target 5xx')
arrow(1105,504,1105,487,gray)
service(SNS,1078,579,'SNS   /   releaseguard-alerts','Alarm actions + CodeDeploy events')
service(IAM,1078,649,'IAM   /   Roles + EC2 profile','SSM • CodeDeploy + CloudWatch agents')
service(Terraform,1078,722,'Terraform   /   Stable resources','releaseguard-tfstate-398915901504','S3 lockfile • prod/terraform.tfstate')
arrow(1060,750,1030,750,purple)
finish('aws-architecture')

start('02','How CodeDeploy restored V2 after traffic shifted')
steps=[
(EC2,'Stable production','V2.0.0   /   d-TWOC5SX6M','Two healthy Blue instances serve','CampusEvents through one target group.',blue),
(Codedeploy,'Copy the serving ASG','Temporary Green fleet','Two new instances use the same subnets.','CodeDeploy installs V3.0.0.',blue),
(ALB,'Begin traffic shift','ValidateService passed','AllowTraffic succeeds on a replacement.','V3 begins receiving requests.',green),
(Codedeploy,'Intentional failure','V3.0.0   /   d-0KF5GU17M','AfterAllowTraffic fails by design.','The deployment enters Failed state.',red),
(Codedeploy,'Automatic rollback','V2.0.0   /   d-BQR4WRUW9','A separate deployment restores V2 traffic','and deregisters failed V3 targets.',red),
(EC2,'Healthy production','V2.0.0   /   two healthy targets','Authorized cleanup later removes the','unused V3 replacement ASG.',green)]
for i,(icon,title,detail,a,b,c) in enumerate(steps):
    x=35+[0,530,1060,1060,530,0][i]
    y=125 if i<3 else 417
    box(x,y,470,235,{green:'#effbf5',red:'#fff5f5'}.get(c,'#f1f7ff'),c)
    label(x+23,y+37,f'0{i+1}   /   '+title,23,c,True)
    service(icon,x+23,y+70,detail)
    label(x+23,y+162,a,18,navy)
    label(x+23,y+193,b,18,navy)
for x in [505,1035]:
    arrow(x,240,x+60,240)
    arrow(x+60,534,x,534,red if x==1035 else green)
arrow(1330,360,1330,417,blue)
box(35,690,1530,128)
label(58,730,'≈ 2 min 22 s',28,navy,True)
label(58,767,'Rollback duration',19)
label(356,731,'This measures the rollback deployment. It does not measure downtime.',21,navy,True)
label(356,768,'Earlier attempt d-8UDPWNZ6M failed ValidateService before traffic shifted. CodeDeploy required no rollback.',19)
finish('blue-green-rollback')
