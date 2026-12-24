const saveOptions = () => {
  const closeAfterSend = document.getElementById('close_after_send').checked;
  chrome.storage.sync.set({ closeAfterSend }, () => {
    const status = document.getElementById('status');
    status.textContent = '已保存';
    setTimeout(() => {
      status.textContent = '';
    }, 900);
  });
};

const restoreOptions = () => {
  chrome.storage.sync.get({ closeAfterSend: false }, (items) => {
    document.getElementById('close_after_send').checked = items.closeAfterSend;
  });
};

document.addEventListener('DOMContentLoaded', restoreOptions);
document.getElementById('save').addEventListener('click', saveOptions);
