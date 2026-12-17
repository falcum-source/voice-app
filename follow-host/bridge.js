// The call ticket stays inside the Destinova page.
const button = document.querySelector('#browse');
if (location.pathname === '/watch' && button) {
  button.dataset.installed = 'yes';
  button.addEventListener('click', async event => {
    if (!event.isTrusted) return;
    button.disabled = true;
    try {
      if (!await chrome.runtime.sendMessage({type:'open'})) throw Error();
    } catch {
      button.disabled = false;
      document.querySelector('#notice').textContent = 'Close any other Follow Host session and try again.';
    }
  });
  document.addEventListener('follow-stop', () => chrome.runtime.sendMessage({type:'stop'}));
  chrome.runtime.onMessage.addListener(message => {
    if (message.type === 'closed') button.disabled = false;
    document.dispatchEvent(new CustomEvent('follow-update', {detail:JSON.stringify(message)}));
  });
}
