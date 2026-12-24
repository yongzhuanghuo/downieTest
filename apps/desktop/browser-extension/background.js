const SCHEME = 'downie4';

function buildOpenUrl(url, postprocessing) {
  if (!url) return '';
  let target = `${SCHEME}://XUOpenLink?url=${encodeURI(url)}`;
  // encodeURI 不编码 & 和 #，放进自定义协议的查询参数前必须转义。
  target = target.replaceAll('&', '%26').replaceAll('#', '%23');
  if (postprocessing) {
    target += `&postprocessing=${encodeURIComponent(postprocessing)}`;
  }
  return target;
}

function wait(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

async function openLinkInDownie(url, postprocessing, tab) {
  if (!url || !tab || typeof tab.id !== 'number') return;
  const actionUrl = buildOpenUrl(url, postprocessing);
  if (!actionUrl) return;
  try {
    await chrome.tabs.update(tab.id, { url: actionUrl });
  } catch (error) {
    console.error('无法发送到 Downie4：', error);
    return;
  }
  const settings = await chrome.storage.sync.get({ closeAfterSend: false });
  if (settings.closeAfterSend) {
    await wait(500);
    try {
      await chrome.tabs.remove(tab.id);
    } catch (_) {
      // 标签页可能已被浏览器关闭或无法关闭，忽略即可。
    }
  }
}

function createMenus() {
  chrome.contextMenus.removeAll(() => {
    chrome.contextMenus.create({
      id: 'open-in-downie',
      title: '用 Downie4 打开链接',
      contexts: ['link'],
    });
    chrome.contextMenus.create({
      id: 'open-in-downie-page',
      title: '用 Downie4 打开当前页面',
      contexts: ['page'],
    });
    chrome.contextMenus.create({
      id: 'open-in-downie-mp4',
      title: '用 Downie4 打开当前页面 [MP4]',
      contexts: ['page'],
    });
    chrome.contextMenus.create({
      id: 'open-in-downie-audio',
      title: '用 Downie4 打开当前页面 [仅音频]',
      contexts: ['page'],
    });
  });
}

chrome.runtime.onInstalled.addListener(createMenus);

try {
  chrome.contextMenus.onClicked.addListener((info, tab) => {
    if (info.menuItemId === 'open-in-downie') {
      openLinkInDownie(info.linkUrl, null, tab);
    } else if (info.menuItemId === 'open-in-downie-page') {
      openLinkInDownie(info.pageUrl, null, tab);
    } else if (info.menuItemId === 'open-in-downie-mp4') {
      openLinkInDownie(info.pageUrl, 'mp4', tab);
    } else if (info.menuItemId === 'open-in-downie-audio') {
      openLinkInDownie(info.pageUrl, 'audio', tab);
    }
  });
} catch (error) {
  console.error(error);
}

chrome.action.onClicked.addListener((tab) => {
  openLinkInDownie(tab && tab.url, null, tab);
});

chrome.commands.onCommand.addListener((command) => {
  let postprocessing = null;
  if (command === 'XUOpenCurrentSite') {
    postprocessing = null;
  } else if (command === 'XUOpenCurrentSiteMP4') {
    postprocessing = 'mp4';
  } else if (command === 'XUOpenCurrentSiteAudio') {
    postprocessing = 'audio';
  } else {
    return;
  }
  chrome.tabs.query({ active: true, lastFocusedWindow: true }, (tabs) => {
    const tab = tabs && tabs[0];
    if (tab) openLinkInDownie(tab.url, postprocessing, tab);
  });
});
