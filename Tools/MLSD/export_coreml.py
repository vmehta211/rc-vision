#!/usr/bin/env python3
"""Pinned official M-LSD FP32 TFLite -> native Core ML. No retraining.
Rebuilds only the dense network (through output map); bounded NMS/TopK is Swift.
Rejects unrecognized graph operators/options rather than approximating them.
"""
import argparse,hashlib,json,math
from pathlib import Path
import numpy as np,tensorflow as tf,coremltools as ct
from tensorflow.lite.python import schema_py_generated as schema
from coremltools.converters.mil import Builder as mb
p=argparse.ArgumentParser();p.add_argument('source',type=Path);p.add_argument('output',type=Path);a=p.parse_args()
blob=a.source.read_bytes();graph=schema.Model.GetRootAsModel(blob,0).Subgraphs(0)
it=tf.lite.Interpreter(model_path=str(a.source),experimental_preserve_all_tensors=True);it.allocate_tensors();details={t['index']:t for t in it.get_tensor_details()};ops=it._get_ops_details()
# Pin the tested upstream binary, not a similarly named third-party checkpoint.
expected='76b2ceae6b5e0000080e4846014dae1c0b653c0288cb70a852ccdc72e74c20b9'
if hashlib.sha256(blob).hexdigest()!=expected:raise ValueError('Unexpected checkpoint')
constants={i:it.get_tensor(i).copy() for i,t in details.items() if i not in {int(x) for o in ops for x in o['outputs']} and i!=int(it.get_input_details()[0]['index'])}
def options(index,cls):
 raw=graph.Operators(index).BuiltinOptions();obj=cls();obj.Init(raw.Bytes,raw.Pos);return obj
@mb.program(input_specs=[mb.TensorSpec(shape=(1,4,512,512))],opset_version=ct.target.iOS16)
def program(image):
 values=dict(constants);values[int(it.get_input_details()[0]['index'])]=image
 for index,op in enumerate(ops):
  if op['op_name']=='STRIDED_SLICE':break # full 16-channel map is the exact network output
  xs=[values[int(i)] for i in op['inputs']];tag=f'layer_{index}';kind=op['op_name'];oid=int(op['outputs'][0])
  if kind in ['CONV_2D','DEPTHWISE_CONV_2D']:
   depth=kind=='DEPTHWISE_CONV_2D';opt=options(index,schema.DepthwiseConv2DOptions if depth else schema.Conv2DOptions)
   weights=xs[1].transpose(3,0,1,2) if depth else xs[1].transpose(0,3,1,2)
   groups=int(details[int(op['inputs'][0])]['shape'][3]) if depth else 1
   strides=[opt.StrideH(),opt.StrideW()];dilation=[opt.DilationHFactor(),opt.DilationWFactor()]
   pads=[]
   for axis in range(2):
    ins=int(details[int(op['inputs'][0])]['shape'][axis+1]);outs=int(details[oid]['shape'][axis+1]);effective=(weights.shape[axis+2]-1)*dilation[axis]+1
    total=max(0,(outs-1)*strides[axis]+effective-ins) if opt.Padding()==schema.Padding.SAME else 0
    pads.extend([total//2,total-total//2])
   y=mb.conv(x=xs[0],weight=weights,bias=xs[2],strides=strides,dilations=dilation,groups=groups,pad_type='custom',pad=pads,name=tag)
   activation=opt.FusedActivationFunction()
   if activation==schema.ActivationFunctionType.RELU6:y=mb.clip(x=y,alpha=0.,beta=6.,name=tag+'_relu6')
   elif activation==schema.ActivationFunctionType.RELU:y=mb.relu(x=y,name=tag+'_relu')
   elif activation!=schema.ActivationFunctionType.NONE:raise ValueError('Unknown activation')
  elif kind in ['DIV','SUB','ADD']:
   y={'DIV':mb.real_div,'SUB':mb.sub,'ADD':mb.add}[kind](x=xs[0],y=xs[1],name=tag)
   if kind=='ADD' and options(index,schema.AddOptions).FusedActivationFunction()!=0:raise ValueError('Activated add')
  elif kind=='PAD':
   pad=xs[1][[0,3,1,2]].reshape(-1).astype(np.int32);y=mb.pad(x=xs[0],pad=pad,mode='constant',constant_val=0.,name=tag)
  elif kind=='RESIZE_BILINEAR':
   opt=options(index,schema.ResizeBilinearOptions)
   mode='STRICT_ALIGN_CORNERS' if opt.AlignCorners() else ('UNALIGN_CORNERS' if opt.HalfPixelCenters() else 'DEFAULT')
   y=mb.resize_bilinear(x=xs[0],target_size_height=int(xs[1][0]),target_size_width=int(xs[1][1]),sampling_mode=mode,name=tag)
  elif kind=='CONCATENATION':
   opt=options(index,schema.ConcatenationOptions);assert opt.Axis() in [3,-1]
   y=mb.concat(values=xs,axis=1,name=tag)
   if opt.FusedActivationFunction()==schema.ActivationFunctionType.RELU6:y=mb.clip(x=y,alpha=0.,beta=6.,name=tag+'_relu6')
   elif opt.FusedActivationFunction()==schema.ActivationFunctionType.RELU:y=mb.relu(x=y,name=tag+'_relu')
   elif opt.FusedActivationFunction()!=0:raise ValueError('Activated concat')
  else:raise ValueError((index,kind))
  values[oid]=y;last=y
 scores=mb.sigmoid(x=mb.slice_by_index(x=last,begin=[0,7,0,0],end=[1,8,256,256]),name='scores')
 displacements=mb.slice_by_index(x=last,begin=[0,8,0,0],end=[1,12,256,256],name='displacements')
 return scores,displacements
model=ct.convert(program,convert_to='mlprogram',minimum_deployment_target=ct.target.iOS16,compute_precision=ct.precision.FLOAT32)
model.author='NAVER Corp.; native conversion for RC Vision';model.license='Apache-2.0';model.short_description='M-LSD 512 large pretrained line evidence; not semantic track recognition'
model.save(str(a.output));print('Saved',a.output)
model=ct.models.MLModel(str(a.output),compute_units=ct.ComputeUnit.CPU_ONLY)
# Full dense output parity on deterministic RGB inputs. No benchmark labels.
rows=[]
for name in ['gray','pattern','noise']:
 rng=np.random.default_rng(42);x=np.ones((1,512,512,4),np.float32)
 if name=='gray':x[:,:,:,:3]=128
 elif name=='noise':x[:,:,:,:3]=rng.uniform(0,255,(1,512,512,3))
 else:
  yy,xx=np.mgrid[:512,:512];x[0,:,:,:3]=np.stack([(xx*3+yy*5)%256,(xx*7+yy*2)%256,(xx*2+yy*11)%256],axis=-1)
 it.set_tensor(it.get_input_details()[0]['index'],x);it.invoke()
 got=model.predict({'image':x.transpose(0,3,1,2).copy()})
 # Find the first logistic input/output and final displacement output by graph semantics.
 logistic=next(o for o in ops if o['op_name']=='LOGISTIC')
 refs={'scores':it.get_tensor(int(logistic['outputs'][0])).transpose(0,3,1,2),'displacements':it.get_tensor(it.get_output_details()[2]['index']).transpose(0,3,1,2)}
 for key,ref in refs.items():
  err=np.abs(ref-got[key]);tolerance=.002 if key=='scores' else .1
  # Displacement tolerance is 0.1 map pixel = <=0.25 source pixel at 640px.
  ok=bool(np.all(err<=tolerance));rows.append({'input':name,'output':key,'maxAbs':float(err.max()),'meanAbs':float(err.mean()),'passed':ok})
  if not ok:raise ValueError(rows[-1])
a.output.with_suffix('.parity.json').write_text(json.dumps({'checkpointSHA256':expected,'coremltools':ct.__version__,'tensorflow':tf.__version__,'comparisons':rows},indent=2))
print('All',len(rows),'dense tensor comparisons passed')
