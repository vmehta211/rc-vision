import json,subprocess,sys,tempfile,unittest
from pathlib import Path
import cv2,numpy as np,torch
from geometry import valid_polygon,polygon_from_mask
from model import CourseNet
HERE=Path(__file__).resolve().parent
class LearningToolsTests(unittest.TestCase):
 def test_polygon_rejects_crossings_short_edges_and_nonfinite(self):
  def p(points):return {'points':[dict(zip(['x','y'],q)) for q in points]}
  self.assertTrue(valid_polygon(p([(.1,.1),(.9,.1),(.9,.9),(.1,.9)])))
  self.assertFalse(valid_polygon(p([(.1,.1),(.9,.9),(.9,.1),(.1,.9)])))
  self.assertFalse(valid_polygon(p([(.1,.1),(.101,.1),(.9,.9)])))
  self.assertFalse(valid_polygon(p([(.1,.1),(.9,.1),(float('nan'),.9)])))
 def test_mask_polygon_stays_within_swift_vertex_limit(self):
  mask=np.zeros((360,640),np.uint8);cv2.ellipse(mask,(320,180),(230,120),0,0,360,1,-1)
  poly=polygon_from_mask(mask);self.assertTrue(valid_polygon(poly));self.assertLessEqual(len(poly['points']),32)
 def test_encoder_freeze_and_output_shapes(self):
  net=CourseNet(pretrained=False);net.freeze();self.assertFalse(any(p.requires_grad for p in net.encoder.parameters()))
  net.freeze(True);self.assertTrue(any(p.requires_grad for p in net.encoder[9:].parameters()))
  net.eval()
  with torch.inference_mode():logits,presence=net(torch.zeros((1,3,128,128)))
  self.assertEqual(tuple(logits.shape),(1,3,128,128));self.assertEqual(tuple(presence.shape),(1,))
 def fixture(self,root):
  rgba=np.full((32,32,4),128,np.uint8);frame=root/'frame.rcframe';frame.write_bytes(b'RCFRAME1 32 32 0.0\n'+rgba.tobytes());return frame
 def test_preparation_rejects_same_pixels_across_partitions(self):
  with tempfile.TemporaryDirectory() as directory:
   root=Path(directory);self.fixture(root);manifest=root/'manifest.json';manifest.write_text(json.dumps({'version':1,'cases':[{'id':'a','session':'a','split':'development','frame':'frame.rcframe'},{'id':'b','session':'b','split':'heldout','frame':'frame.rcframe'}]}))
   result=subprocess.run([sys.executable,str(HERE/'prepare_dataset.py'),str(root/'data'),str(manifest)],capture_output=True,text=True)
   self.assertNotEqual(result.returncode,0);self.assertIn('Pixel leakage',result.stderr)
 def test_inference_never_opens_reference_labels(self):
  with tempfile.TemporaryDirectory() as directory:
   root=Path(directory);self.fixture(root);manifest=root/'manifest.json';manifest.write_text(json.dumps({'version':1,'cases':[{'id':'a','session':'a','split':'heldout','frame':'frame.rcframe','reference':'does-not-exist.json'}]}))
   model=CourseNet(pretrained=False);checkpoint=root/'test.pt';torch.save({'state':model.state_dict(),'size':128},checkpoint)
   result=subprocess.run([sys.executable,str(HERE/'infer.py'),str(manifest),str(checkpoint),str(root/'out')],capture_output=True,text=True)
   self.assertEqual(result.returncode,0,result.stderr);self.assertFalse(json.loads((root/'out/inference.json').read_text())['labelsRead'])
 def test_report_has_static_fallback_and_safe_json(self):
  from html.parser import HTMLParser
  class EmbeddedJSON(HTMLParser):
   def __init__(self):super().__init__();self.active=False;self.data=''
   def handle_starttag(self,tag,attrs):
    if tag=='script' and dict(attrs).get('id')=='comparison-data':self.active=True
   def handle_endtag(self,tag):
    if tag=='script':self.active=False
   def handle_data(self,text):
    if self.active:self.data+=text
  with tempfile.TemporaryDirectory() as directory:
   root=Path(directory);self.fixture(root);manifest=root/'manifest.json';manifest.write_text(json.dumps({'version':1,'cases':[{'id':'a','session':'a','split':'heldout','frame':'frame.rcframe'}]}))
   score={'detected':False,'falsePositive':False,'gateExpected':False,'gateDetected':False}
   report={'manifestSHA256':'same-input','cases':[{'id':'a','frameSHA256':'same-pixels','split':'heldout','score':score}]}
   path=root/'score.json';path.write_text(json.dumps(report));pred=root/'pred.json';pred.write_text('{}');name='Example </script> suite'
   result=subprocess.run([sys.executable,str(HERE/'report.py'),str(root/'out'),'--suite',name,str(manifest),str(path),str(path),str(pred)],capture_output=True,text=True)
   self.assertEqual(result.returncode,0,result.stderr);page=(root/'out/index.html').read_text();parser=EmbeddedJSON();parser.feed(page)
   self.assertEqual(json.loads(parser.data)['summary'][0]['suite'],name)
   self.assertIn('<noscript>',page);self.assertIn('data:image/jpeg;base64,',page);self.assertNotIn('__INITIAL_',page)
if __name__=='__main__':
 torch.set_num_threads(2);unittest.main()
