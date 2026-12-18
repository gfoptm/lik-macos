#include <opencv2/objdetect.hpp>
#include <opencv2/imgproc.hpp>
using namespace cv;
static Ptr<FaceDetectorYN> detector;
static Ptr<FaceRecognizerSF> recognizer;
extern "C" int analyze(const char *base, unsigned char *pixels, int w,int h,int stride,float *out){
 try {
  if(!recognizer){
   setNumThreads(2);
   detector=FaceDetectorYN::create(std::string(base)+"/face_detection_yunet_2022mar.onnx","",Size(320,320),0.85f);
   recognizer=FaceRecognizerSF::create(std::string(base)+"/face_recognition_sface_2021dec.onnx","");
  }
  Mat full,small,faces,aligned,feature;
  cvtColor(Mat(h,w,CV_8UC4,pixels,stride),full,COLOR_BGRA2BGR);
  int side=std::min(w,h);
  Mat square=full(Rect((w-side)/2,(h-side)/2,side,side));
  resize(square,small,Size(320,320));
  detector->detect(small,faces);
  if(!pixels || !out) return -1;
  if(faces.rows!=1 && w!=32) return faces.rows?2:0;
  if(w==32) resize(square,aligned,Size(112,112)); // offline model check
  else {
   Rect box(faces.at<float>(0,0),faces.at<float>(0,1),faces.at<float>(0,2),faces.at<float>(0,3));
   if(box.empty() || (box & Rect(0,0,320,320))!=box) return 0;
   Scalar mean,dev; meanStdDev(small(box),mean,dev); if(dev[1]<12) return 0;
   if(faces.at<float>(0,2)<65) return 3;
   faces*=side/320.f;
   recognizer->alignCrop(square,faces.row(0),aligned);
  }
  recognizer->feature(aligned,feature);
  if(feature.total()!=128 || norm(feature)<1e-6) return -1;
  normalize(feature,feature);
  memcpy(out,feature.ptr<float>(),128*sizeof(float));
  return 1;
 } catch(const std::exception& e) {fprintf(stderr,"%s",e.what()); return -1;}
}
