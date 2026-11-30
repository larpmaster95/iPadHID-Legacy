#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <sys/time.h>
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <mach/mach_time.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <netinet/tcp.h>
#import <arpa/inet.h>
#import <unistd.h>
#import <errno.h>
#import <math.h>
#import <stdio.h>
#import <string.h>

// Private iOS 12 ABI, arm64 only. Resolve at runtime to avoid a hard load failure.
typedef CFTypeRef HIDRef;
static HIDRef (*makeClient)(CFAllocatorRef);
static HIDRef (*makeKey)(CFAllocatorRef,uint64_t,uint32_t,uint32_t,int,uint32_t);
static HIDRef (*makeHand)(CFAllocatorRef,uint64_t,uint32_t,uint32_t,uint32_t,uint32_t,uint32_t,double,double,double,double,double,int,int,uint32_t);
static HIDRef (*makeFinger)(CFAllocatorRef,uint64_t,uint32_t,uint32_t,uint32_t,double,double,double,double,double,int,int,uint32_t);
static void (*appendEvent)(HIDRef,HIDRef,uint32_t);
static void (*setSender)(HIDRef,uint64_t);
static void (*setFloat)(HIDRef,uint32_t,double);
static NSUInteger touchEvents, keyEvents;
// Nonzero, bridge-specific synthetic sender identifier (not a physical device ID).
static const uint64_t bridgeSender = 0x4950414448494401ULL;
enum { DigitizerRange=1, DigitizerTouch=2, DigitizerPosition=4, DigitizerIdentity=32, DigitizerAttribute=64, DigitizerMajorRadius=0xB0014, DigitizerMinorRadius=0xB0015, DigitizerIntegrated=0xB0019 };
static void (*setInteger)(HIDRef,uint32_t,CFIndex);
static void (*dispatchEvent)(HIDRef,HIDRef);
static HIDRef client;
static BOOL loadHID(void) {
    void *lib = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY | RTLD_LOCAL);
    if (!lib) return NO;
#define RESOLVE(var,name) do { *(void **)(&var) = dlsym(lib,name); if (!var) return NO; } while(0)
    RESOLVE(makeClient,"IOHIDEventSystemClientCreate");
    RESOLVE(makeKey,"IOHIDEventCreateKeyboardEvent");
    RESOLVE(makeHand,"IOHIDEventCreateDigitizerEvent");
    RESOLVE(makeFinger,"IOHIDEventCreateDigitizerFingerEvent");
    RESOLVE(appendEvent,"IOHIDEventAppendEvent");
    RESOLVE(setInteger,"IOHIDEventSetIntegerValue");
    RESOLVE(dispatchEvent,"IOHIDEventSystemClientDispatchEvent");
#undef RESOLVE
    *(void **)(&setSender) = dlsym(lib,"IOHIDEventSetSenderID");
    *(void **)(&setFloat) = dlsym(lib,"IOHIDEventSetFloatValue");
    NSLog(@"[iPadHID] HID metadata APIs: sender=%d radius=%d",setSender!=NULL,setFloat!=NULL);
    client = makeClient(kCFAllocatorDefault);
    return client != NULL;
}

// All session state and event dispatch are confined to the main thread.
static NSInteger state; // 0 off; 1 awaiting approval; 2 active; 3 rejected/stopped
static NSUInteger generation;
static NSMutableIndexSet *held;
static BOOL touching;
static int orientation; // 0 portrait, 1 landscape home-right, 2 home-left
static BOOL gaming;
typedef struct { BOOL down; double x,y; } Contact;
static Contact contacts[8];
static double px=.5,py=.5;
static UIWindow *approvalWindow;
static __weak UIWindow *previousWindow;
static UIWindow *overlay;
static UIView *cursor;
static UIButton *stopButton;
static NSTimeInterval deadline;
static BOOL unlocked(void) {
    Class cls=NSClassFromString(@"SBLockScreenManager");
    SEL shared=NSSelectorFromString(@"sharedInstance"), locked=NSSelectorFromString(@"isUILocked");
    if (!cls || ![cls respondsToSelector:shared]) return NO;
    id manager=((id(*)(id,SEL))objc_msgSend)(cls,shared);
    if (!manager || ![manager respondsToSelector:locked]) return NO;
    return !((BOOL(*)(id,SEL))objc_msgSend)(manager,locked);
}
static double clamp(double n) { return fmin(.995,fmax(.005,n)); }
static BOOL emit(HIDRef event) {
    if(!event)return NO;
    if(setSender)setSender(event,bridgeSender);
    dispatchEvent(client,event);CFRelease(event);return YES;
}
static void key(unsigned usage,BOOL down) {
    // Page 0x07: USB keyboard/keypad usage table, independent of text fields.
    if(emit(makeKey(kCFAllocatorDefault,mach_absolute_time(),7,usage,down,0)))keyEvents++;
}
// All coordinates arrive in the selected logical orientation. HID uses portrait-native coordinates.
static void nativePoint(double *x,double *y) {
    double a=*x,b=*y;
    if(orientation==1){*x=1-b;*y=a;}
    else if(orientation==2){*x=b;*y=1-a;}
}
static void contact(unsigned slot,double x,double y,BOOL down) {
    if(slot>=8)return;
    Contact old=contacts[slot];
    if(!old.down && !down)return;
    contacts[slot]=(Contact){down,clamp(x),clamp(y)};
    BOOL any=NO;
    for(int i=0;i<8;i++) if(contacts[i].down)any=YES;
    uint32_t changed=(old.down==down)?(DigitizerPosition|DigitizerAttribute):(DigitizerRange|DigitizerTouch|DigitizerPosition|DigitizerIdentity);
    uint64_t ts=mach_absolute_time();
    HIDRef hand=makeHand(kCFAllocatorDefault,ts,3,0,1,changed,0,0,0,0,0,0,0,any,0);
    if(!hand){contacts[slot]=old;return;}
    setInteger(hand,DigitizerIntegrated,1);
    for(unsigned i=0;i<8;i++){
        Contact c=contacts[i];
        if(!c.down && i!=slot)continue;
        double a=c.x,b=c.y;nativePoint(&a,&b);
        HIDRef child=makeFinger(kCFAllocatorDefault,ts,i+1,i+1,i==slot?changed:0,a,b,0,0,0,c.down,c.down,0);
        if(!child){CFRelease(hand);contacts[slot]=old;return;}
        if(setFloat){setFloat(child,DigitizerMajorRadius,c.down?5.0:0.0);setFloat(child,DigitizerMinorRadius,c.down?5.0:0.0);}
        appendEvent(hand,child,0);CFRelease(child);
    }
    if(emit(hand))touchEvents++;
}
static void finger(double x,double y,BOOL down,BOOL moving) {
    (void)moving;contact(0,x,y,down);
}
static void releaseAll(void) {
    [held enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop){key((unsigned)i,NO);}];
    [held removeAllIndexes];
    for(unsigned i=0;i<8;i++)if(contacts[i].down)contact(i,contacts[i].x,contacts[i].y,NO);
    touching=NO;
}
@interface BridgeOverlay : UIWindow
@end
@implementation BridgeOverlay
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)event {
    UIView *v=[super hitTest:p withEvent:event];
    return (v && (v==stopButton || [v isDescendantOfView:stopButton]))?v:nil;
}
@end
static void updateCursor(void) {
    if(!cursor || !overlay) return;
    // Convert logical coordinates for the SpringBoard overlay.
    CGRect b=overlay.bounds;
    double x=px,y=py;nativePoint(&x,&y);
    // SpringBoard overlay uses its own bounds; orientation is selected on the PC.
    if(b.size.height>b.size.width)cursor.center=CGPointMake(x*b.size.width,y*b.size.height);
    else cursor.center=CGPointMake(px*b.size.width,py*b.size.height);
}
static void hideApproval(void) {
    approvalWindow.hidden=YES; approvalWindow=nil;
    if(previousWindow && !previousWindow.hidden) [previousWindow makeKeyWindow];
    previousWindow=nil;
}
static void endSession(void) {
    if(state==2) releaseAll();
    if(state==1) hideApproval();
    overlay.hidden=YES;overlay=nil;cursor=nil;stopButton=nil;
    state=3;
}
@interface BridgeActions : NSObject
- (void)stop:(id)sender;
@end
@implementation BridgeActions
- (void)stop:(id)sender { endSession(); }
@end
static BridgeActions *actions;
static void showOverlay(void) {
    overlay=[[BridgeOverlay alloc] initWithFrame:UIScreen.mainScreen.bounds];
    overlay.backgroundColor=UIColor.clearColor;
    overlay.windowLevel=UIWindowLevelAlert+1;
    UIViewController *vc=[UIViewController new]; vc.view.backgroundColor=UIColor.clearColor;
    overlay.rootViewController=vc;
    cursor=[[UIView alloc] initWithFrame:CGRectMake(0,0,18,18)];
    cursor.backgroundColor=[UIColor colorWithWhite:0 alpha:.75];
    cursor.layer.cornerRadius=9; cursor.layer.borderColor=UIColor.whiteColor.CGColor;cursor.layer.borderWidth=2;
    cursor.userInteractionEnabled=NO;[vc.view addSubview:cursor];
    stopButton=[UIButton buttonWithType:UIButtonTypeSystem];
    stopButton.frame=CGRectMake(10,28,150,36);stopButton.backgroundColor=[UIColor colorWithRed:.6 green:.1 blue:.1 alpha:.95];
    stopButton.layer.cornerRadius=8;[stopButton setTitle:@"PC connected · Stop" forState:UIControlStateNormal];
    [stopButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    stopButton.titleLabel.font=[UIFont boldSystemFontOfSize:12];
    [stopButton addTarget:actions action:@selector(stop:) forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:stopButton];
    overlay.hidden=NO;updateCursor(); // do not take keyboard focus
}
static void askApproval(void) {
    if(!unlocked()){state=3;return;}
    state=1;generation++;NSUInteger g=generation;
    previousWindow=UIApplication.sharedApplication.keyWindow;
    approvalWindow=[[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    approvalWindow.windowLevel=UIWindowLevelAlert+2;
    UIViewController *vc=[UIViewController new];vc.view.backgroundColor=UIColor.clearColor;
    approvalWindow.rootViewController=vc;[approvalWindow makeKeyAndVisible];
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"iPadHID Legacy" message:@"Allow the PC connected through your SSH tunnel to send keyboard and touch input? Only approve your own connection. Lock the iPad or tap Stop to end the session." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Deny" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x){if(state==1 && generation==g)endSession();}]];
    [a addAction:[UIAlertAction actionWithTitle:@"Allow" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x){
        if(state!=1 || generation!=g)return;
        hideApproval();if(!unlocked()){state=3;return;}
        touchEvents=keyEvents=0;px=py=.5;orientation=0;gaming=NO;memset(contacts,0,sizeof(contacts));deadline=NSProcessInfo.processInfo.systemUptime+1800;state=2;showOverlay();
    }]];
    [vc presentViewController:a animated:YES completion:nil];
}
static BOOL active(void) {
    if(state==2 && (!unlocked() || NSProcessInfo.processInfo.systemUptime>=deadline)) endSession();
    if(state==1 && !unlocked()) endSession();
    return state==2;
}
static BOOL processLine(const char *line) {
    if(!active())return NO;
    unsigned u;int d;double x,y;char extra;
    if(!strcmp(line,"PING"))return YES;
    if(sscanf(line,"MODE %d %c",&d,&extra)==1 && (d==0||d==1)){
        releaseAll();gaming=d;cursor.hidden=gaming;return YES;
    }
    if(sscanf(line,"ORIENT %d %c",&d,&extra)==1 && d>=0&&d<=2){
        releaseAll();orientation=d;updateCursor();return YES;
    }
    if(sscanf(line,"T %u %d %lf %lf %c",&u,&d,&x,&y,&extra)==4 && gaming && u<8 && (d==0||d==1) && isfinite(x)&&isfinite(y)&&x>=0&&x<=1&&y>=0&&y<=1){
        contact(u,x,y,d);return YES;
    }
    if(!strcmp(line,"RESET")){releaseAll();return YES;}
    if(!strcmp(line,"QUIT")){endSession();return NO;}
    if(sscanf(line,"K %u %d %c",&u,&d,&extra)==2 && ((u>=4 && u<=115)||(u>=224 && u<=231)) && (d==0||d==1)){
        if(d && ![held containsIndex:u]){[held addIndex:u];key(u,YES);}
        else if(!d && [held containsIndex:u]){[held removeIndex:u];key(u,NO);}
        return YES;
    }
    if(sscanf(line,"M %lf %lf %c",&x,&y,&extra)==2 && isfinite(x)&&isfinite(y)&&x>=0&&x<=1&&y>=0&&y<=1){
        px=clamp(x);py=clamp(y);updateCursor();if(touching)finger(px,py,YES,YES);return YES;
    }
    if(sscanf(line,"B %d %c",&d,&extra)==1 && (d==0||d==1)){
        if(touching!=(BOOL)d){touching=(BOOL)d;finger(px,py,touching,NO);}return YES;
    }
    return NO;
}
static BOOL sendText(int fd,const char *s){
    size_t left=strlen(s);while(left){ssize_t n=send(fd,s,left,0);if(n<=0)return NO;s+=n;left-=(size_t)n;}return YES;
}
static void serveClient(int fd){
    int one=1;setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&one,sizeof(one));
    setsockopt(fd,IPPROTO_TCP,TCP_NODELAY,&one,sizeof(one));
    struct timeval timeout={1,0};setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,sizeof(timeout));
    if(!sendText(fd,"APPROVAL\n"))return;
    dispatch_sync(dispatch_get_main_queue(),^{askApproval();});
    BOOL allowed=NO;
    for(int i=0;i<300;i++){
        __block NSInteger s;dispatch_sync(dispatch_get_main_queue(),^{active();s=state;});
        if(s==2){allowed=YES;break;}if(s!=1)break;usleep(100000);
    }
    if(!allowed){sendText(fd,"DENIED\n");return;}
    if(!sendText(fd,"READY\n"))return;
    char chunk[512],line[128];size_t used=0;int idle=0;
    while(1){
        __block BOOL ok;dispatch_sync(dispatch_get_main_queue(),^{ok=active();});if(!ok)break;
        ssize_t n=recv(fd,chunk,sizeof(chunk),0);
        if(n==0)break;
        if(n<0){if(errno==EINTR)continue;if((errno==EAGAIN||errno==EWOULDBLOCK)&&++idle<8)continue;break;}
        idle=0;
        for(ssize_t i=0;i<n;i++){
            char ch=chunk[i];if(ch=='\r')continue;
            if(ch=='\n'){
                line[used]=0;char local[128];memcpy(local,line,used+1);used=0;
                NSString *cmd=[[NSString alloc] initWithUTF8String:local];if(!cmd)return;
                if([cmd isEqualToString:@"STATUS"]){
                    __block NSString *reply;dispatch_sync(dispatch_get_main_queue(),^{if(active())reply=[NSString stringWithFormat:@"STATUS keys=%lu touches=%lu sender=%d radius=%d\n",(unsigned long)keyEvents,(unsigned long)touchEvents,setSender!=NULL,setFloat!=NULL];});
                    if(!reply || !sendText(fd,reply.UTF8String))return;
                    continue;
                }
                dispatch_sync(dispatch_get_main_queue(),^{ok=processLine(cmd.UTF8String);});if(!ok)return;
            }else{if((unsigned char)ch<32||(unsigned char)ch>126||used>=sizeof(line)-1)return;line[used++]=ch;}
        }
    }
}
static void startServer(void){
    int s=socket(AF_INET,SOCK_STREAM,0);if(s<0)return;
    int yes=1;setsockopt(s,SOL_SOCKET,SO_REUSEADDR,&yes,sizeof(yes));
    struct sockaddr_in a={0};a.sin_len=sizeof(a);a.sin_family=AF_INET;a.sin_port=htons(49321);a.sin_addr.s_addr=htonl(INADDR_LOOPBACK);
    if(bind(s,(struct sockaddr*)&a,sizeof(a))<0 || listen(s,1)<0){NSLog(@"[iPadHID] listener failed: %s",strerror(errno));close(s);return;}
    NSLog(@"[iPadHID] local listener ready");
    while(1){int fd=accept(s,NULL,NULL);if(fd<0){if(errno==EINTR)continue;break;}@autoreleasepool{serveClient(fd);close(fd);dispatch_sync(dispatch_get_main_queue(),^{endSession();state=0;});}}
    close(s);
}
__attribute__((constructor)) static void initialise(void){
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,3*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        if(!loadHID()){NSLog(@"[iPadHID] required HID API unavailable");return;}
        held=[NSMutableIndexSet new];actions=[BridgeActions new];
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{startServer();});
    });
}
