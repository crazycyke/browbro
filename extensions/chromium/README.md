# Open in BrowBro (Chrome, Edge, Brave, Vivaldi, Arc)

Sends the page you're on, or a link you right-click, to BrowBro. BrowBro's picker shows, so
you can open it in another browser or profile.

- **Toolbar button:** opens the current page in BrowBro. Give it a keyboard shortcut at
  `chrome://extensions/shortcuts` (Edge: `edge://extensions/shortcuts`).
- **Right-click a link → Open Link in BrowBro**, or right-click the page → **Open Page in BrowBro**.

The first time, the browser asks whether to open BrowBro: tick **Always allow** and click
**Open**.

## Install

1. Open `chrome://extensions` (Edge: `edge://extensions`, Brave: `brave://extensions`).
2. Turn on **Developer mode**.
3. Click **Load unpacked** and choose this `chromium` folder.

Keep the folder where it is: the browser loads the extension from it.

## Privacy

The extension has no access to your pages. It only sees the address of the page or link
when you click its button or menu item, and passes that to BrowBro on your Mac
(`browbro://pick?url=…`). Only http and https links are sent. Nothing goes over the network.
