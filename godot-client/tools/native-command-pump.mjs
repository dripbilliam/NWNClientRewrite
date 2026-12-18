// Control messages must be able to interrupt a handshake or pending game action.
// Invoke them in arrival order; only ordinary game commands share the serial lane.
export class NativeCommandPump {
 constructor(command,onError){this.command=command;this.onError=onError;this.queue=Promise.resolve();this.tasks=new Set();}
 push(message){
  const control=message.kind==='hello'||message.kind==='browser-input'||message.kind==='login-profile-input'||message.kind.startsWith('lobby-')||['browser-observed','finished','game-object-cache-config','stock-debug-assert','debug-assert-event'].includes(message.kind);
  // An empty page has no completion packet. A close or a new page selection
  // must not wait on every outstanding page of a superseded All request.
  // Keep the original command order, including in-flight transport sends.
  let scan;
  if((message.inventoryRole??'primary')==='primary'&&!message.windowOnly&&
     ['inventory-open','inventory-close','inventory-page'].includes(message.kind)){
   this.backpackScan?.abort();
   const waitsForPage=message.allBackpackPages===true||
    message.kind==='inventory-page'&&message.retainBackpackRows===true;
   scan=waitsForPage?new AbortController():undefined;
   this.backpackScan=scan;
  }
  const run=()=>this.command(message,scan?.signal);
  const task=(control?Promise.resolve().then(run):this.queue.then(run)).catch(error=>this.onError(error,message));
  if(!control)this.queue=task;
  this.tasks.add(task);void task.finally(()=>this.tasks.delete(task));return task;
 }
}
