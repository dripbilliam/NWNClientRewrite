'use strict';
// Only loaded by the isolated Wizard macro trial. Match completed requests
// against original-server BICs. The client updates its own bar after a send.
const expected=[{type:18,label:'macro',line:'##macrocheck'},{type:0,label:'',line:''}];
const matches=(value,want)=>value?.type===want.type&&value.commandLabel===want.label&&value.commandLine===want.line;
const owns=(owner,session,connection,lobby)=>session===owner&&session===lobby.session&&!session.closed&&
 connection===lobby.connection&&lobby.selected==='installed:wizard.bic'&&session.phase==='playing';
const same=(a,b)=>a.connection===b.connection&&a.generation===b.generation&&a.areaId===b.areaId&&a.actorId===b.actorId;

function trial(report){
 const sends=report.macroAssignments=[],exports=report.macroExports=[];
 let owner;
 return {
  assigned(session,input,lobby,button){
   // The independent sheet and spell tests also bind unused Shift slots.
   if(button.type!==18&&(sends.length!==1||button.type!==0))return;
   const want=expected[sends.length];
   if(!want||sends.length!==exports.length||!matches(button,want)||input.index!==12||
      !owns(owner??session,session,input.connection,lobby)||session.areaGeneration!==input.generation||
      session.world.localObjectId!==input.actorId||session.world.areaId!==input.areaId)
    throw Error('Unexpected shortcut assignment in the isolated macro trial');
   owner=session;
   const {connection,generation,areaId,actorId,index}=input;
   sends.push({connection,generation,areaId,actorId,index,type:button.type,sent:true});
  },
  exported(session,connection,lobby,bic){
   const sent=sends[exports.length],want=expected[exports.length];
   if(!sent||!owns(owner,session,connection,lobby)||!session.pendingCharacterExport||
      !same(sent,{connection,generation:session.areaGeneration,areaId:session.world.areaId,actorId:session.world.localObjectId}))
    throw Error('Unowned Wizard macro export');
   const row=bic.QBList?.[sent.index];
   // Empty BIC rows normally omit both command fields.
   const valid=Array.isArray(bic.QBList)&&bic.QBList.length===36&&row?.QBObjectType===want.type&&
    (row.QBCommandLabel??'')===want.label&&(row.QBCommandLine??'')===want.line;
   exports.push({...sent,count:bic.QBList?.length,serverType:row?.QBObjectType,valid});
   if(!valid)throw Error('The server-exported Wizard shortcut did not match the completed assignment');
   return {id:'alloy-macro-trial',name:'Isolated Wizard'};
  }
 };
}

function verified(first,report){
 const proof=first?.macroCheck,save=proof?.save;
 if(!save||proof.index!==12||proof.sends!==0||!proof.restored||!proof.closed||
    !save.clean||!save.closed||save.index!==12||save.requests?.length!==2||save.receipts?.length!==2||
    save.receipts[0]<1||save.receipts[1]!==save.receipts[0]+1||!(save.before<save.assigned&&save.assigned<save.restored)||
    report.nativeExportRequests!==2||report.macroAssignments?.length!==2||report.macroExports?.length!==2)return false;
 const scope={connection:first.connection,generation:first.generation,areaId:first.area_id,actorId:first.controlled.id};
 return expected.every((want,i)=>{
  const input=save.requests[i],sent=report.macroAssignments[i],reply=report.macroExports[i];
  return input?.index===12&&matches(input,want)&&input.actorId===scope.actorId&&input.generation===scope.generation&&
   input.areaId===scope.areaId&&same(sent,scope)&&sent.index===12&&sent.type===want.type&&sent.sent===true&&
   same(reply,scope)&&reply.index===12&&reply.count===36&&reply.serverType===want.type&&reply.valid===true;
 });
}
module.exports={trial,verified};
