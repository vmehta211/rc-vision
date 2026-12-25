"""Normalized course geometry validation matching Swift TrackPolygon's limits."""
import math
import cv2
import numpy as np

def valid_polygon(polygon):
 points=[(p['x'],p['y']) for p in polygon.get('points',[])]
 if not 3<=len(points)<=32 or not all(math.isfinite(v) and 0<=v<=1 for p in points for v in p):return False
 def cross(a,b,c):return (b[0]-a[0])*(c[1]-a[1])-(b[1]-a[1])*(c[0]-a[0])
 area=0
 for i,a in enumerate(points):
  b=points[(i+1)%len(points)]
  if math.dist(a,b)<.003:return False
  area+=a[0]*b[1]-b[0]*a[1]
  for j in range(i+2,len(points)):
   if i==0 and j==len(points)-1:continue
   c=points[j];d=points[(j+1)%len(points)]
   if max(min(a[0],b[0]),min(c[0],d[0]))<=min(max(a[0],b[0]),max(c[0],d[0]))+1e-10 and max(min(a[1],b[1]),min(c[1],d[1]))<=min(max(a[1],b[1]),max(c[1],d[1]))+1e-10 and cross(a,b,c)*cross(a,b,d)<=1e-14 and cross(c,d,a)*cross(c,d,b)<=1e-14:return False
 return abs(area)/2>=.0005

def polygon_from_mask(binary):
 binary=np.asarray(binary,np.uint8)
 contours,_=cv2.findContours(binary,cv2.RETR_EXTERNAL,cv2.CHAIN_APPROX_SIMPLE)
 if not contours:return None
 contour=max(contours,key=cv2.contourArea)
 if cv2.contourArea(contour)<.005*binary.size:return None
 h,w=binary.shape
 for epsilon in [2,2.5,3,4,5,6,8]:
  approx=cv2.approxPolyDP(contour,epsilon,True).reshape(-1,2)
  polygon={'points':[{'x':float(x)/w,'y':float(y)/h} for x,y in approx]}
  if valid_polygon(polygon):return polygon
 return None

def polygon_mask(poly,w,h):
 out=np.zeros((h,w),np.uint8)
 cv2.fillPoly(out,[np.array([[p['x']*w,p['y']*h] for p in poly['points']],np.int32)],1)
 return out
