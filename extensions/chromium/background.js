// Open in BrowBro: hands the current page or a link to BrowBro through a
// browbro://pick link, so BrowBro's picker shows and you choose where it opens.
// The browser asks the first time whether to open BrowBro; tick "Always allow".
// Only http and https pages and links are sent. Nothing else leaves the browser.

const PAGE_MENU = "browbro-page";
const LINK_MENU = "browbro-link";

function sendToBrowBro(tabId, url) {
  if (!url || !/^https?:\/\//i.test(url)) return;   // not a web page: nothing to send
  const command = "browbro://pick?url=" + encodeURIComponent(url);
  // Navigating to the browbro: link opens BrowBro; the tab stays on its page.
  chrome.tabs.update(tabId, { url: command });
}

chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.removeAll(() => {
    chrome.contextMenus.create({ id: PAGE_MENU, title: "Open Page in BrowBro", contexts: ["page"] });
    chrome.contextMenus.create({ id: LINK_MENU, title: "Open Link in BrowBro", contexts: ["link"] });
  });
});

// Toolbar button (or its keyboard shortcut, set in the browser's extension shortcuts).
chrome.action.onClicked.addListener((tab) => sendToBrowBro(tab.id, tab.url));

chrome.contextMenus.onClicked.addListener((info, tab) => {
  if (!tab) return;
  if (info.menuItemId === LINK_MENU) sendToBrowBro(tab.id, info.linkUrl);
  if (info.menuItemId === PAGE_MENU) sendToBrowBro(tab.id, info.pageUrl || tab.url);
});
