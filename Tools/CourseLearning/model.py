"""Small torchvision ImageNet-pretrained encoder + trainable segmentation decoder.
Transfer-learning experiment only, not bundled in RC Vision.
"""
import torch
from torch import nn
from torch.nn import functional as F
from torchvision.models import mobilenet_v3_small,MobileNet_V3_Small_Weights
class CourseNet(nn.Module):
 def __init__(self,pretrained=True):
  super().__init__();self.encoder=mobilenet_v3_small(weights=MobileNet_V3_Small_Weights.IMAGENET1K_V1 if pretrained else None).features
  self.indices=[0,1,3,8,12];self.lateral=nn.ModuleList([nn.Conv2d(c,32,1) for c in [16,16,24,48,576]])
  self.head=nn.Sequential(nn.Conv2d(32,32,3,padding=1),nn.ReLU(),nn.Conv2d(32,3,1));self.presence=nn.Linear(576,1)
  self.register_buffer('mean',torch.tensor([.485,.456,.406])[None,:,None,None]);self.register_buffer('std',torch.tensor([.229,.224,.225])[None,:,None,None])
 def freeze(self,unfreeze_last=False):
  for param in self.encoder.parameters():param.requires_grad=False
  if unfreeze_last:
   for layer in self.encoder[9:]:
    for param in layer.parameters():param.requires_grad=True
  self.encoder.eval()
 def forward(self,x):
  size=x.shape[-2:];x=(x-self.mean)/self.std;features=[]
  for i,layer in enumerate(self.encoder):
   x=layer(x)
   if i in self.indices:features.append(x)
  presence=self.presence(F.adaptive_avg_pool2d(features[-1],1).flatten(1)).squeeze(1)
  x=self.lateral[-1](features[-1])
  for i in range(len(features)-2,-1,-1):x=F.interpolate(x,size=features[i].shape[-2:],mode='bilinear',align_corners=False)+self.lateral[i](features[i])
  return F.interpolate(self.head(x),size=size,mode='bilinear',align_corners=False),presence
