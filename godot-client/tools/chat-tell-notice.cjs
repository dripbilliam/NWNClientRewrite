const requestKind = 'chat-tell-notice-request';
const resultKind = 'chat-tell-notice-result';
const noticeOptions = Object.freeze({
 title: 'NWNAnalog',
 body: 'You received a tell.',
 silent: true,
});
let nextRequestId = 0;

function showChatTellNotice(Notification) {
 return new Promise(resolve => {
  let notice;
  let timer;
  function finish(shown) {
   clearTimeout(timer);
   notice?.removeListener('show', onShow);
   notice?.removeListener('failed', onFailure);
   resolve(shown);
  }
  const onShow = () => finish(true);
  const onFailure = () => finish(false);
  try {
   if (!Notification?.isSupported()) return finish(false);
   notice = new Notification(noticeOptions);
   notice.once('show', onShow);
   notice.once('failed', onFailure);
   timer = setTimeout(onFailure, 700);
   notice.show();
  } catch {
   finish(false);
  }
 });
}

function installChatTellNoticeBroker(child, Notification) {
 const listener = async message => {
  if (message?.kind !== requestKind || !Number.isSafeInteger(message.id) || message.id < 1) return;
  const shown = await showChatTellNotice(Notification);
  if (child.connected) child.send({kind: resultKind, id: message.id, shown}, () => {});
 };
 child.on('message', listener);
 return () => child.off('message', listener);
}

function requestChatTellNotice(ipc = process) {
 if (!ipc.connected || typeof ipc.send !== 'function') return Promise.resolve(false);
 return new Promise(resolve => {
  const id = ++nextRequestId;
  const finish = shown => {
   clearTimeout(timer);
   ipc.off('message', onResult);
   ipc.off('disconnect', onDisconnect);
   resolve(shown);
  };
  const onResult = message => {
   if (message?.kind === resultKind && message.id === id) finish(message.shown === true);
  };
  const onDisconnect = () => finish(false);
  const timer = setTimeout(onDisconnect, 1100);
  ipc.on('message', onResult);
  ipc.once('disconnect', onDisconnect);
  try {
   ipc.send({kind: requestKind, id}, error => {
    if (error) finish(false);
   });
  } catch {
   finish(false);
  }
 });
}

module.exports = {installChatTellNoticeBroker, requestChatTellNotice};
