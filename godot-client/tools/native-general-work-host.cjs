const version=1;

function createGeneralWorkHost({send,currentConnection}) {
 let enabled=false,closed=false,nextId=1;
 const pending=new Map();
 const emit=(kind,job)=>send({kind,requestId:job.id,connection:job.connection});
 function settle(job,error,failed,value) {
  if(!pending.delete(job.id))return;
  job.signal?.removeEventListener('abort',job.abort);
  if(failed)job.reject(error);else job.resolve(value);
 }
 function cancel(job,error) {
  emit('general-work-cancel',job);
  settle(job,error,true);
 }
 function run(work,{connection=currentConnection(),signal}={}) {
  if(closed)return Promise.reject(Error('Client background-work bridge retired'));
  if(!enabled)return work();
  if(signal?.aborted)return Promise.reject(signal.reason);
  if(connection!==currentConnection())return Promise.reject(Error('Client background-work owner retired'));
  return new Promise((resolve,reject)=>{
   const id=nextId++;
   const job={id,connection,signal,work,resolve,reject,started:false,
    abort:()=>{if(!job.started&&pending.has(id))cancel(job,signal.reason);}};
   signal?.addEventListener('abort',job.abort,{once:true});
   pending.set(id,job);
   emit('general-work-acquire',job);
  });
 }
 function started(message) {
  if(!enabled||closed||!Number.isSafeInteger(message.requestId)||typeof message.admitted!=='boolean')return false;
  const job=pending.get(message.requestId);
  if(!job||job.started||message.connection!==job.connection)return false;
  if(!message.admitted){
   settle(job,Error('Client background work could not enter its queue'),true);
   return true;
  }
  if(job.connection!==currentConnection()){
   cancel(job,Error('Client background-work owner retired'));
   return true;
  }
  job.started=true;
  const finish=(error,failed,value)=>{
   if(!pending.has(job.id))return;
   emit('general-work-complete',job);
   settle(job,error,failed,value);
  };
  Promise.resolve().then(()=>{
   if(closed||job.connection!==currentConnection())throw Error('Client background-work owner retired');
   job.signal?.throwIfAborted();
   return job.work();
  }).then(value=>finish(null,false,value),error=>finish(error,true));
  return true;
 }
 function close() {
  if(closed)return;
  closed=true;
  for(const job of pending.values())settle(job,Error('Client background-work bridge retired'),true);
 }
 return{negotiate:value=>{enabled=value===version;},available:()=>enabled&&!closed,run,started,close};
}

module.exports={createGeneralWorkHost};
