#!/usr/bin/env python3
from pathlib import Path
import json,hashlib,argparse
import numpy as np
import onnx,coremltools as ct
from onnx import numpy_helper,helper
from coremltools.converters.mil import Builder as mb
from coremltools.converters.mil.mil import types

parser=argparse.ArgumentParser(description="Convert the pinned Apache-2.0 NanoTrack v2 ONNX pair to native Core ML packages. No training.")
parser.add_argument('source',type=Path);parser.add_argument('destination',type=Path)
args=parser.parse_args();source=args.source;dest=args.destination;dest.mkdir(parents=True,exist_ok=True)
expected={'nanotrack_backbone_sim.onnx':'530bdd0cd00f19afab79a863e71ba71e3312395a5dc9151af675082bdaaa2fc4','nanotrack_head_sim.onnx':'0d8c0637be849f092cc7236cae02e55c8b9455ebe37ba50601d6115db4247cd9'}
for name,digest in expected.items():
    if hashlib.sha256((source/name).read_bytes()).hexdigest()!=digest:raise ValueError('Unexpected model/checkpoint: '+name)

def convert(path,name,shapes,names,outputs):
 graph=onnx.load(path).graph
 constants={v.name:numpy_helper.to_array(v).copy() for v in graph.initializer}
 def build(*inputs):
  values=dict(constants);values.update(zip([v.name for v in graph.input],inputs))
  for i,node in enumerate(graph.node):
   xs=[values[n] if n else None for n in node.input];a={v.name:helper.get_attribute_value(v) for v in node.attribute};op=node.op_type;tag=f'layer_{i}'
   if op=='Conv':
    assert a.get('auto_pad',b'NOTSET') in [b'NOTSET',b'']
    pads=a.get('pads',[0,0,0,0]);kw={'x':xs[0],'weight':xs[1],'strides':a.get('strides',[1,1]),'dilations':a.get('dilations',[1,1]),'groups':a.get('group',1),'pad_type':'custom','pad':[pads[0],pads[2],pads[1],pads[3]],'name':tag}
    if len(xs)>2:kw['bias']=xs[2]
    y=mb.conv(**kw)
   elif op=='Relu':y=mb.relu(x=xs[0],name=tag)
   elif op=='HardSwish':y=mb.mul(x=xs[0],y=mb.sigmoid_hard(x=xs[0],alpha=1/6,beta=.5),name=tag)
   elif op=='HardSigmoid':y=mb.sigmoid_hard(x=xs[0],alpha=a.get('alpha',.2),beta=a.get('beta',.5),name=tag)
   elif op=='GlobalAveragePool':y=mb.reduce_mean(x=xs[0],axes=[2,3],keep_dims=True,name=tag)
   elif op=='Reshape':
    assert a.get('allowzero',0)==0
    y=mb.reshape(x=xs[0],shape=xs[1].astype(np.int32),name=tag)
   elif op=='Gemm':
    assert a.get('alpha',1)==1 and a.get('beta',1)==1 and not a.get('transA',0)
    y=mb.linear(x=xs[0],weight=xs[1] if a.get('transB',0) else xs[1].T,bias=xs[2],name=tag)
   elif op=='Mul':y=mb.mul(x=xs[0],y=xs[1],name=tag)
   elif op=='Add':y=mb.add(x=xs[0],y=xs[1],name=tag)
   elif op=='Transpose':y=mb.transpose(x=xs[0],perm=a['perm'],name=tag)
   elif op=='MatMul':y=mb.matmul(x=xs[0],y=xs[1],name=tag)
   elif op=='Clip':y=mb.clip(x=xs[0],alpha=float(xs[1]),beta=float(xs[2]),name=tag)
   elif op=='Sigmoid':y=mb.sigmoid(x=xs[0],name=tag)
   elif op=='Exp':y=mb.exp(x=xs[0],name=tag)
   else:raise ValueError(op)
   assert len(node.output)==1;values[node.output[0]]=y
  return tuple(mb.identity(x=values[v.name],name=out) for v,out in zip(graph.output,outputs))
 # mb.program needs a function with positional arguments, not a variadic signature.
 if len(shapes)==1:
  @mb.program(input_specs=[mb.TensorSpec(shape=shapes[0],dtype=types.fp32)],opset_version=ct.target.iOS16)
  def program(image):return build(image)
 else:
  @mb.program(input_specs=[mb.TensorSpec(shape=s,dtype=types.fp32) for s in shapes],opset_version=ct.target.iOS16)
  def program(template,search):return build(template,search)
 model=ct.convert(program,convert_to='mlprogram',minimum_deployment_target=ct.target.iOS16,compute_precision=ct.precision.FLOAT32,compute_units=ct.ComputeUnit.CPU_ONLY)
 model.author='RC Vision; pretrained NanoTrack v2 by HonglinChu and contributors'
 model.license='Apache-2.0; see bundled NanoTrack LICENSE and NOTICE'
 model.short_description='Pinned NanoTrack v2; native tracking, not semantic car detection'
 model.user_defined_metadata['upstream_commit']='248663fde6bf7c40190cf10ee396d5662919ecd3'
 model.save(str(dest/(name+'.mlpackage')))
 print('SAVED',name,flush=True)
convert(source/'nanotrack_backbone_sim.onnx','NanoTemplate',[(1,3,127,127)],['image'],['features'])
convert(source/'nanotrack_backbone_sim.onnx','NanoSearch',[(1,3,255,255)],['image'],['features'])
convert(source/'nanotrack_head_sim.onnx','NanoHead',[(1,48,8,8),(1,48,16,16)],['template','search'],['scores','boxes'])

manifest={'upstream':'HonglinChu/SiamTrackers','commit':'248663fde6bf7c40190cf10ee396d5662919ecd3','onnxSHA256':expected,'precision':'float32','coremltools':ct.__version__,'onnx':onnx.__version__,'input':'RGB 0..255 NCHW','template':[1,3,127,127],'search':[1,3,255,255]}
(dest/'conversion.json').write_text(json.dumps(manifest,indent=2))
