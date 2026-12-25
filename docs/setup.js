const switches = document.querySelectorAll('[data-os]');
const steps = [...document.querySelectorAll('input[type="checkbox"]')];
const progress = document.querySelector('progress');
const label = document.querySelector('#progress-label');
const key = 'xiaomi-notify-setup';
let state = {};
try { state = JSON.parse(localStorage.getItem(key)) || {}; } catch { /* Storage is optional. */ }
let platform = state.platform || (/Linux/i.test(navigator.platform) ? 'ubuntu' : 'windows');

function update() {
  const done = steps.filter(input => input.checked).map(input => input.id);
  progress.value = done.length;
  label.textContent = done.length === steps.length ? 'Setup complete' : `${done.length} of ${steps.length} steps complete`;
  state[platform] = done;
  state.platform = platform;
  try { localStorage.setItem(key, JSON.stringify(state)); } catch { /* Keep progress for this visit. */ }
}

function selectPlatform(os) {
  platform = os;
  switches.forEach(button => button.setAttribute('aria-pressed', button.dataset.os === os));
  document.querySelectorAll('[data-for]').forEach(item => { item.hidden = item.dataset.for !== os; });
  steps.forEach(input => { input.checked = state[os]?.includes(input.id) || false; });
  update();
}

switches.forEach(button => button.addEventListener('click', () => selectPlatform(button.dataset.os)));
steps.forEach(input => input.addEventListener('change', update));
document.querySelector('#reset').addEventListener('click', () => {
  steps.forEach(input => { input.checked = false; });
  update();
});
document.querySelector('#copy').addEventListener('click', async event => {
  const button = event.currentTarget;
  const command = document.querySelector('.command code');
  try {
    await navigator.clipboard.writeText(command.textContent);
    button.textContent = 'Copied';
  } catch {
    const range = document.createRange();
    range.selectNodeContents(command);
    getSelection().removeAllRanges();
    getSelection().addRange(range);
    button.textContent = 'Selected';
  }
  setTimeout(() => { button.textContent = 'Copy'; }, 2000);
});
selectPlatform(platform);
