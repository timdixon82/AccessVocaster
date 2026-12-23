// Read-only Focusrite Vocaster Two hardware state prototype (firmware 1769).
// Protocol facts cross-checked against the Linux driver and live device observation. No code copied.
// See docs/protocol-facts.md.
// No configuration writes, driver detach, audio claims, or firmware access.
#include <libusb.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#ifdef _WIN32
#include <windows.h>
static void sleep_ms(unsigned ms) { Sleep(ms); }
#else
#include <time.h>
static void sleep_ms(unsigned ms) { struct timespec t={ms/1000,(long)(ms%1000)*1000000}; nanosleep(&t,NULL); }
#endif
static volatile sig_atomic_t stopping=0;
static void stop(int sig) {(void)sig;stopping=1;}
static libusb_context *ctx;
static libusb_device_handle *handle;
static int iface=-1, claimed=0;
static unsigned char ep;
static uint16_t seq;
static void u32(unsigned char *p,uint32_t x){for(int i=0;i<4;i++)p[i]=(unsigned char)(x>>(8*i));}
static void u16(unsigned char *p,uint16_t x){p[0]=(unsigned char)x;p[1]=(unsigned char)(x>>8);}
static uint32_t g32(const unsigned char *p){return (uint32_t)p[0]|((uint32_t)p[1]<<8)|((uint32_t)p[2]<<16)|((uint32_t)p[3]<<24);}
static uint16_t g16(const unsigned char *p){return (uint16_t)(p[0]|(p[1]<<8));}
static int control(unsigned char type,unsigned char request,unsigned char *buf,int length){
 int n=libusb_control_transfer(handle,type,request,0,(uint16_t)iface,buf,(uint16_t)length,1000);
 if(n!=length){fprintf(stderr,"USB control failed: %s\n",n<0?libusb_error_name(n):"short transfer");return -1;}return 0;
}
static int command(uint32_t cmd,const unsigned char *payload,int plen,unsigned char *out,int olen){
 // Restrict commands to session initialization and reading data.
 if(cmd!=0 && cmd!=2 && cmd!=0x00800000)return -1;
 unsigned char req[128]={0},resp[128]={0},notify[64];uint16_t s=seq++;
 if(plen<0||plen>112||olen<0||olen>112)return -1;
 u32(req,cmd);u16(req+4,(uint16_t)plen);u16(req+6,s);
 if(plen)memcpy(req+16,payload,(size_t)plen);
 if(control(0x21,2,req,16+plen))return -1;
 int ack=0;
 for(int i=0;i<10&&!stopping;i++){
  int actual=0,r=libusb_interrupt_transfer(handle,ep,notify,sizeof notify,&actual,150);
  if(r==LIBUSB_ERROR_TIMEOUT)continue;
  if(r<0){fprintf(stderr,"USB notification failed: %s\n",libusb_error_name(r));return -1;}
  if(actual>=4&&(g32(notify)&1)){ack=1;break;}
 }
 if(!ack)return -1;
 if(control(0xa1,3,resp,16+olen))return -1;
 if(g32(resp)!=cmd||(g16(resp+6)!=s&&!(s==1&&g16(resp+6)==0))||g16(resp+4)!=olen||g32(resp+8)||g32(resp+12)){
   fprintf(stderr,"USB response validation failed\n");return -1;
 }
 if(olen)memcpy(out,resp+16,(size_t)olen);return 0;
}
static int read_register(uint32_t offset,int n,unsigned char *out){
 unsigned char p[8];u32(p,offset);u32(p+4,(uint32_t)n);return command(0x00800000,p,8,out,n);
}
static void disconnect(void){
 if(claimed)libusb_release_interface(handle,iface);
 if(handle)libusb_close(handle);
 if(ctx)libusb_exit(ctx);
 claimed=0;handle=NULL;ctx=NULL;iface=-1;ep=0;
}
static int connect_device(void){
 int r=libusb_init(&ctx);if(r<0)return -1;
 handle=libusb_open_device_with_vid_pid(ctx,0x1235,0x8217);
 if(!handle){fprintf(stderr,"Vocaster Two not accessible\n");return -1;}
 struct libusb_device_descriptor desc;
 if(libusb_get_device_descriptor(libusb_get_device(handle),&desc)<0||desc.bcdDevice!=1769){
  fprintf(stderr,"Unsupported Vocaster firmware; not reading unknown registers\n");return -1;
 }
 struct libusb_config_descriptor *cfg=NULL;
 if(libusb_get_active_config_descriptor(libusb_get_device(handle),&cfg)<0)return -1;
 for(int i=0;i<cfg->bNumInterfaces;i++){
  const struct libusb_interface_descriptor *d=&cfg->interface[i].altsetting[0];
  if(d->bInterfaceClass!=255||d->bInterfaceNumber!=3)continue;
  for(int j=0;j<d->bNumEndpoints;j++){
   const struct libusb_endpoint_descriptor *e=&d->endpoint[j];
   if((e->bEndpointAddress&0x80)&&((e->bmAttributes&3)==3)){iface=d->bInterfaceNumber;ep=e->bEndpointAddress;}
  }
 }
 libusb_free_config_descriptor(cfg);
 if(iface!=3||!ep)return -1;
 if((r=libusb_claim_interface(handle,iface))<0){fprintf(stderr,"Control interface unavailable: %s. Close Vocaster Hub before retrying.\n",libusb_error_name(r));return -1;}
 claimed=1;unsigned char b[84];
 if(control(0xa1,0,b,24))return -1;
 sleep_ms(20);seq=1;
 if(command(0,NULL,0,NULL,0))return -1;
 seq=1;return command(2,NULL,0,b,84);
}
typedef struct {unsigned char mute[2],gain[2],enhance[2],auto_on[2],auto_status[2],phantom,front_panel,bt_power,bt_volume;} State;
static int snapshot(State *s){
 unsigned char inputs[8],controls[27],bt[2];
 if(read_register(0x1be,8,inputs)||read_register(0x9c,27,controls)||read_register(0xbe,2,bt))return -1;
 for(int i=0;i<2;i++){
  if(inputs[i]>1||inputs[2+i]>1||inputs[6+i]>1||controls[i+3]>70)return -1;
  s->mute[i]=inputs[i];s->auto_on[i]=inputs[2+i];s->auto_status[i]=inputs[4+i];s->enhance[i]=inputs[6+i];s->gain[i]=controls[i+3];
 }
 s->phantom=controls[0]&3; s->front_panel=controls[18]; s->bt_power=bt[0]; s->bt_volume=bt[1];return 0;
}
static void print_state(const State *s){
 printf("{\"connected\":true,\"mute\":[%u,%u],\"gain\":[%u,%u],\"enhance\":[%u,%u],\"autoOn\":[%u,%u],\"autoStatus\":[%u,%u],\"phantom\":[%u,%u],\"frontPanel\":%u,\"bluetoothPower\":%u,\"bluetoothVolume\":%u}\n",s->mute[0],s->mute[1],s->gain[0],s->gain[1],s->enhance[0],s->enhance[1],s->auto_on[0],s->auto_on[1],s->auto_status[0],s->auto_status[1],s->phantom&1,(s->phantom>>1)&1,s->front_panel,s->bt_power,s->bt_volume);fflush(stdout);
}
int main(int argc,char **argv){
 int watch=argc==2&&!strcmp(argv[1],"--watch");
 if(argc>1&&!watch){fprintf(stderr,"Usage: vocaster-usb [--watch]\n");return 1;}
 signal(SIGINT,stop);signal(SIGTERM,stop);
 int disconnected=0;
 do{
  if(connect_device()==0){
   State previous={0},current={0};int first=1;
   while(!stopping&&snapshot(&current)==0){
    if(first||memcmp(&previous,&current,sizeof current)!=0){print_state(&current);previous=current;first=0;disconnected=0;}
    if(!watch){disconnect();return 0;}
    sleep_ms(60);
   }
  }
  disconnect();
  if(!watch)return 2;
  if(!stopping&&!disconnected){puts("{\"connected\":false}");fflush(stdout);disconnected=1;}
  if(!stopping)sleep_ms(2000);
 }while(!stopping);
 return 0;
}
