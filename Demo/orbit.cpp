// Small deterministic two-take fixture, fixed lens, different lighting and orbits.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
using namespace std;
constexpr int W=960,H=540;
using V = float __attribute__((ext_vector_type(3)));
float sat(float v){return max(0.f,min(v,1.f));}
float hash2(int a,int b){uint32_t h=a*73856093u+b*19349663u;h=(h^(h>>16))*0x7feb352du;h=(h^(h>>15))*0x846ca68bu;return (h^(h>>16))/4294967296.f;}
float noise(float a,float b){
 int i=floorf(a),j=floorf(b);float u=a-i,v=b-j;u=u*u*(3-2*u);v=v*v*(3-2*v);
 return (hash2(i,j)*(1-u)+hash2(i+1,j)*u)*(1-v)+(hash2(i,j+1)*(1-u)+hash2(i+1,j+1)*u)*v;
}
float fb(float a,float b){float f=0,k=.5;for(int n=0;n<8;n++){f+=k*noise(a,b);k*=.53;float x=1.72*a-1.13*b;b=1.13*a+1.72*b;a=x;}return f;}
V mix(V a,V b,float t){return a+(b-a)*sat(t);}
float sq(float a){return a*a;}
unsigned char img[H][W][3];
int main(int argc,char**argv){
 bool cool=argc>1;
 float clouds[H][W],ridge[6][W];
 for(int j=0;j<H;j++)for(int i=0;i<W;i++) clouds[j][i]=fb(i*.003f,j*.013f+23*cool);
 for(int k=0;k<6;k++)for(int i=0;i<W;i++){
   float x=(i-W*.5f)/H;
   ridge[k][i]=.645f+.031f*k-.20f*powf(abs(x),1.2f)+(.41f-fb(x*(3+k*.42f)+30,52*k+11+4*cool))*(.24f+.03f*k);
 }
 V fire=cool?V{.35,.81,1.0}:V{1,.47,.19}, core=cool?V{.91,1,1}:V{1,.91,.60};
 for(int n=0;n<120;n++){
  float t=n/24.f;
  float sx=cool?.34f-.14f*t:-.308f+.133f*t, sy=cool?.27f+.061f*t:.513f-.079f*t;
  float radius=cool?.103f:.127f;
  for(int j=0;j<H;j++)for(int i=0;i<W;i++){
    float x=(i-W*.5f)/H,y=float(j)/H,dy=y;
    float wave=0;
    if(y>.775f){
       float deep=(y-.775f)/.225f;
       wave=(noise(16*x+0.25f*t,y*345+3*t)-.5f)*(.006f+.034f*deep)+.003f*sinf(495*y+6*t);
       dy=1.55f-y+wave;
    }
    float a=x-sx,b=dy-sy,r=sqrtf(a*a+b*b),edge=r-radius;
    float mist=clouds[int(min(.999f,dy)*H)][i], haze=powf(sat(dy*1.43f),2.f);
    V c=mix(V{.012,.028,.064},cool?V{.105,.245,.33}:V{.39,.21,.22},haze);
    c+=V{.08,.105,.18}*sat((mist-.26f)*1.7f);
    c+=fire*(.65f*expf(-r*3.5f)+.30f*expf(-abs(b)*10.f));
    c+=fire*(.66f*expf(-abs(edge)*19.f)+.31f*haze);
    c*=1-.52f*sat((mist-.485f)*4.f);
    if(hash2(i,j)>.9983f)c+=core*hash2(j,i)*sat(1-2*dy);
    if(edge<0){
       V disk=mix(V{.013,.019,.04},fire*.19f,expf(edge*21)*sat((b+.09f)*7));
       c=mix(disk,c,sat(1+edge*490.f));
    }
    c+=core*expf(-abs(edge)*345.f)*(1.4f+.9f*a/radius);
    c+=fire*expf(-abs(edge)*110.f)*sat(a*13);
    float glint=expf(-38*sqrtf(sq(a-radius*.91f)+sq(b-.40f*radius)));
    c+=core*(glint*1.75f+expf(-abs(b-.40f*radius)*650-abs(a-radius)*7)*.44f);
    for(int k=0;k<6;k++)if(dy>ridge[k][i]){
       float fade=expf(-.52f*k);
       float sun=expf(-3.4f*abs(a));
       V depth=V{.014,.026,.047}+V{.084,.12,.18}*fade+fire*(.67f*fade*(.48f+sun)+.14f*sun);
       c=depth+fire*(.054f*expf(-abs(dy-ridge[k][i])*45)*sun);
    }
    if(y>.775f){
       c=c*.62f+fire*expf(-abs(a+wave*2)*18.f)*(.23f+sat(45*wave)*1.3f)+V{.009,.014,.024};
    }
    c*=sat(1.14f-.47f*x*x-.75f*sq(y-.54f));
    c+=.023f*(hash2(i+3*n,j)-.5f);
    for(int k=0;k<3;k++)img[j][i][k]=(unsigned char)(sat(c[k])*255);
  }
  fwrite(img,1,sizeof img,stdout);
 }
}
