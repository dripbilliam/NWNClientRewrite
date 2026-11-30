// Display discovery and an exclusive mode lease for the calling game window.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <tlhelp32.h>
#include <ctype.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static int screen_count=0,errors=0;
static void mode(const DEVMODEW *value){
 printf("{\"width\":%lu,\"height\":%lu,\"refresh\":%lu,\"depth\":%lu}",(unsigned long)value->dmPelsWidth,(unsigned long)value->dmPelsHeight,(unsigned long)value->dmDisplayFrequency,(unsigned long)value->dmBitsPerPel);
}
static void device_name(const WCHAR *name){
 putchar('"');
 for(;*name;name++){
  if(*name=='\\'||*name=='"')putchar('\\');
  if(*name>=32&&*name<=126)putchar((int)*name);
 }
 putchar('"');
}
static BOOL read_mode(const WCHAR *device,DWORD index,DEVMODEW *value){
 ZeroMemory(value,sizeof(*value));
 value->dmSize=sizeof(*value);
 return EnumDisplaySettingsExW(device,index,value,0);
}
static BOOL CALLBACK monitor(HMONITOR handle,HDC dc,LPRECT rectangle,LPARAM context){
 MONITORINFOEXW info;DEVMODEW current,item;DWORD index;int count=0;
 (void)dc;(void)rectangle;(void)context;ZeroMemory(&info,sizeof(info));info.cbSize=sizeof(info);
 if(!GetMonitorInfoW(handle,(MONITORINFO *)&info)){errors++;return TRUE;}
 if(screen_count)putchar(',');
 printf("{\"index\":%d,\"primary\":%s,\"position\":[%ld,%ld],\"size\":[%ld,%ld],\"device\":",screen_count++,(info.dwFlags&MONITORINFOF_PRIMARY)?"true":"false",info.rcMonitor.left,info.rcMonitor.top,info.rcMonitor.right-info.rcMonitor.left,info.rcMonitor.bottom-info.rcMonitor.top);
 device_name(info.szDevice);
 fputs(",\"current\":",stdout);
 if(read_mode(info.szDevice,ENUM_CURRENT_SETTINGS,&current))mode(&current);else{fputs("null",stdout);errors++;}
 fputs(",\"modes\":[",stdout);
 for(index=0;index<8192;index++){
  if(!read_mode(info.szDevice,index,&item))break;
  if(!item.dmPelsWidth||!item.dmPelsHeight)continue;
  if(count++)putchar(',');mode(&item);
 }
 if(index==8192)errors++;
 fputs("]}",stdout);return TRUE;
}
typedef struct {
 WCHAR device[CCHDEVICENAME];
 DEVMODEW original;
 DEVMODEW applied;
 HANDLE mutex;
} Lease;

static BOOL exact_mode(const DEVMODEW *a,const DEVMODEW *b){
 return a->dmPelsWidth==b->dmPelsWidth&&a->dmPelsHeight==b->dmPelsHeight&&
  a->dmDisplayFrequency==b->dmDisplayFrequency&&a->dmBitsPerPel==b->dmBitsPerPel;
}
static LONG change_mode(const WCHAR *device,const DEVMODEW *mode,DWORD flags){
 DEVMODEW physical=*mode;
 physical.dmFields&=DM_BITSPERPEL|DM_PELSWIDTH|DM_PELSHEIGHT|DM_DISPLAYFREQUENCY|DM_DISPLAYFLAGS;
 return ChangeDisplaySettingsExW(device,&physical,NULL,flags,NULL);
}
static void release_monitor(Lease *lease){
 if(!lease->mutex)return;
 ReleaseMutex(lease->mutex);
 CloseHandle(lease->mutex);
 lease->mutex=NULL;
}
static LONG restore(Lease *lease){
 DEVMODEW current;
 LONG result;
 if(!lease->mutex)return DISP_CHANGE_SUCCESSFUL;
 if(!read_mode(lease->device,ENUM_CURRENT_SETTINGS,&current))return DISP_CHANGE_FAILED;
 if(exact_mode(&current,&lease->original)){
  release_monitor(lease);
  return DISP_CHANGE_SUCCESSFUL;
 }
 // The desktop has moved on to a mode owned by something else.
 if(!exact_mode(&current,&lease->applied)){
  release_monitor(lease);
  return DISP_CHANGE_FAILED;
 }
 result=change_mode(lease->device,&lease->original,0);
 if(result!=DISP_CHANGE_SUCCESSFUL)return result;
 if(!read_mode(lease->device,ENUM_CURRENT_SETTINGS,&current)||
    !exact_mode(&current,&lease->original))return DISP_CHANGE_FAILED;
 release_monitor(lease);
 return DISP_CHANGE_SUCCESSFUL;
}
static LONG restore_on_exit(Lease *lease){
 LONG result=restore(lease);
 // The parent cannot retry after EOF. Give transient display read errors a
 // short chance to settle without overriding a verified newer desktop mode.
 for(unsigned retry=0;result!=DISP_CHANGE_SUCCESSFUL&&lease->mutex&&retry<3;retry++){
  Sleep(50);
  result=restore(lease);
 }
 return result;
}
static BOOL monitor_for_window(HWND window,DWORD owner,MONITORINFOEXW *info){
 DWORD actual=0;
 HMONITOR found;
 GetWindowThreadProcessId(window,&actual);
 if(actual!=owner)return FALSE;
 found=MonitorFromWindow(window,MONITOR_DEFAULTTONULL);
 if(!found)return FALSE;
 ZeroMemory(info,sizeof(*info));
 info->cbSize=sizeof(*info);
 return GetMonitorInfoW(found,(MONITORINFO *)info);
}
static BOOL select_exact(const WCHAR *device,DWORD width,DWORD height,DWORD hz,DWORD depth,DEVMODEW *result){
 for(DWORD index=0;index<8192&&read_mode(device,index,result);index++){
  if(result->dmPelsWidth==width&&result->dmPelsHeight==height&&
     result->dmDisplayFrequency==hz&&result->dmBitsPerPel==depth)return TRUE;
 }
 return FALSE;
}
static BOOL lock_monitor(Lease *lease,const WCHAR *device,const DEVMODEW *current){
 WCHAR name[64];
 DWORD result;
 const WCHAR *tail=wcsrchr(device,L'\\');
 if(swprintf_s(name,_countof(name),L"Local\\NwnDisplayMode-%ls",tail==NULL?device:tail+1)<0)return FALSE;
 lease->mutex=CreateMutexW(NULL,FALSE,name);
 if(!lease->mutex)return FALSE;
 result=WaitForSingleObject(lease->mutex,0);
 if(result!=WAIT_OBJECT_0&&result!=WAIT_ABANDONED){
  CloseHandle(lease->mutex);
  lease->mutex=NULL;
  return FALSE;
 }
 wcscpy_s(lease->device,_countof(lease->device),device);
 lease->original=*current;
 lease->applied=*current;
 return TRUE;
}
static void respond(LONG status,const Lease *lease,const DEVMODEW *current){
 printf("{\"status\":%ld,\"leased\":%s,\"current\":",status,lease->mutex?"true":"false");
 if(current)mode(current);else fputs("null",stdout);
 fputs("}\n",stdout);
 fflush(stdout);
}
static void apply_command(HWND window,DWORD owner,Lease *lease,const char *command){
 MONITORINFOEXW info;
 DEVMODEW next,current,confirmed;
 WCHAR device[CCHDEVICENAME];
 DWORD width,height,hz,depth;
 char utf8_device[CCHDEVICENAME],trailing;
 BOOL testing=strncmp(command,"test ",5)==0;
 LONG result=DISP_CHANGE_BADPARAM;
 if(sscanf_s(command+(testing?5:4),"%lu %lu %lu %lu %31s %c",&width,&height,&hz,&depth,
    utf8_device,(unsigned)_countof(utf8_device),&trailing,1u)!=5||
    !MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,utf8_device,-1,device,_countof(device))||
    !monitor_for_window(window,owner,&info)||wcscmp(device,info.szDevice)!=0||
    (lease->mutex&&wcscmp(device,lease->device)!=0)){
  respond(result,lease,NULL);
  return;
 }
 if(!read_mode(device,ENUM_CURRENT_SETTINGS,&current)||
    !select_exact(device,width,height,hz,depth,&next)){
  respond(DISP_CHANGE_BADMODE,lease,NULL);
  return;
 }
 result=change_mode(device,&next,CDS_TEST);
 if(result!=DISP_CHANGE_SUCCESSFUL||testing){
  respond(result,lease,&current);
  return;
 }
 if(lease->mutex&&!exact_mode(&current,&lease->applied)){
  release_monitor(lease);
  respond(DISP_CHANGE_FAILED,lease,&current);
  return;
 }
 if(!lease->mutex&&!lock_monitor(lease,device,&current)){
  respond(DISP_CHANGE_FAILED,lease,&current);
  return;
 }
 if(!exact_mode(&next,&current))result=change_mode(device,&next,CDS_FULLSCREEN);
 if(result==DISP_CHANGE_SUCCESSFUL){
  lease->applied=next;
  if(!read_mode(device,ENUM_CURRENT_SETTINGS,&confirmed)||!exact_mode(&next,&confirmed)){
   LONG reversed=change_mode(device,&current,CDS_FULLSCREEN);
   if(reversed==DISP_CHANGE_SUCCESSFUL&&read_mode(device,ENUM_CURRENT_SETTINGS,&confirmed)&&
      exact_mode(&current,&confirmed))lease->applied=current;
   result=DISP_CHANGE_FAILED;
  }
 }
 if(result!=DISP_CHANGE_SUCCESSFUL&&exact_mode(&lease->applied,&lease->original))release_monitor(lease);
 respond(result,lease,result==DISP_CHANGE_SUCCESSFUL?&confirmed:NULL);
}
static DWORD parent_pid(void){
 DWORD self=GetCurrentProcessId(),result=0;
 HANDLE snapshot=CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS,0);
 PROCESSENTRY32W entry;
 if(snapshot==INVALID_HANDLE_VALUE)return 0;
 ZeroMemory(&entry,sizeof(entry));
 entry.dwSize=sizeof(entry);
 if(Process32FirstW(snapshot,&entry)){
  do{
   if(entry.th32ProcessID==self){result=entry.th32ParentProcessID;break;}
  }while(Process32NextW(snapshot,&entry));
 }
 CloseHandle(snapshot);
 return result;
}
static unsigned long long number(const char *arg){
 char *end=NULL;
 unsigned long long value;
 if(!isdigit((unsigned char)*arg))return 0;
 errno=0;
 value=strtoull(arg,&end,10);
 return errno||*end!='\0'?0:value;
}
static int lease_loop(const char *window_arg,const char *pid_arg){
 const unsigned long long window_value=number(window_arg),pid=number(pid_arg);
 MONITORINFOEXW info;
 Lease lease={0};
 HANDLE parent;
 char command[160];
 HWND window=(HWND)(UINT_PTR)window_value;
 if(!window_value||!pid||pid!=parent_pid()||!monitor_for_window(window,(DWORD)pid,&info))return 2;
 parent=OpenProcess(SYNCHRONIZE,FALSE,(DWORD)pid);
 if(!parent)return 2;
 while(fgets(command,sizeof(command),stdin)&&WaitForSingleObject(parent,0)==WAIT_TIMEOUT){
  if(strcmp(command,"restore\n")==0){
   respond(restore(&lease),&lease,NULL);
  }else if(strncmp(command,"set ",4)==0||strncmp(command,"test ",5)==0){
   apply_command(window,(DWORD)pid,&lease,command);
  }else{
   respond(DISP_CHANGE_BADPARAM,&lease,NULL);
  }
 }
 // Windows closes the anonymous pipe on normal and abnormal parent exit.
 LONG restored=restore_on_exit(&lease);
 release_monitor(&lease);
 CloseHandle(parent);
 return restored==DISP_CHANGE_SUCCESSFUL?0:1;
}
int main(int argc,char **argv){
 SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
 if(argc==4&&strcmp(argv[1],"--lease")==0)return lease_loop(argv[2],argv[3]);
 if(argc!=1)return 2;
 fputs("{\"screens\":[",stdout);
 if(!EnumDisplayMonitors(NULL,NULL,monitor,0))errors++;
 printf("],\"errors\":%d,\"readOnly\":true}\n",errors);
 return errors?1:0;
}
