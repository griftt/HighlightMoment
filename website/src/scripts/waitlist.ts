import { DEFAULT_CONTACT_EMAIL } from '../data/content';
import { t } from '../data/i18n';
import { showToast } from './toast';

type StatusState = 'hint' | 'success' | 'info' | 'error';
type SubmitState = 'idle' | 'busy' | 'done';

export function initWaitlist(): void {
  const form = document.getElementById('waitlist-form') as HTMLFormElement | null;
  const emailInput = document.getElementById('waitlist-email') as HTMLInputElement | null;
  const statusEl = document.getElementById('waitlist-status') as HTMLElement | null;
  const submitBtn = document.getElementById('waitlist-submit') as HTMLButtonElement | null;
  if (!form || !emailInput || !statusEl || !submitBtn) return;

  const setStatus = (message: string, state: StatusState): void => {
    statusEl.textContent = t(message);
    statusEl.dataset.state = state;
    statusEl.setAttribute('data-i18n', message);
    statusEl.setAttribute('data-i18n-orig', message);
  };

  const setSubmit = (label: string, state: SubmitState): void => {
    submitBtn.textContent = t(label);
    submitBtn.dataset.state = state;
    submitBtn.setAttribute('aria-busy', state === 'busy' ? 'true' : 'false');
    submitBtn.setAttribute('data-i18n', label);
    submitBtn.setAttribute('data-i18n-orig', label);
  };

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    const email = emailInput.value.trim();
    if (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      setStatus('Please enter a valid email address.', 'error');
      showToast({
        id: 'waitlist',
        kind: 'warning',
        title: t('Please enter a valid email address.'),
        duration: 3500,
      });
      emailInput.focus();
      return;
    }

    const endpoint = form.dataset.endpoint || '';
    const apiKey = form.dataset.apiKey || '';
    const contact = form.dataset.email || DEFAULT_CONTACT_EMAIL;

    if (endpoint) {
      submitBtn.disabled = true;
      setSubmit('Joining...', 'busy');
      showToast({
        id: 'waitlist',
        kind: 'loading',
        title: t('Joining the list…'),
        description: t('Hang tight, this only takes a second.'),
      });

      try {
        const headers: Record<string, string> = {
          'Content-Type': 'application/json',
          Accept: 'application/json',
        };
        if (apiKey) {
          headers.apikey = apiKey;
          headers.Authorization = `Bearer ${apiKey}`;
        }
        const res = await fetch(endpoint, {
          method: 'POST',
          headers,
          body: JSON.stringify({ email, source: 'highlightmoment-landing', platform: 'macOS' }),
        });

        if (res.ok) {
          setStatus('You are on the list. We will email you when the notarized macOS build is ready.', 'success');
          setSubmit("✓ You're on the list", 'done');
          form.reset();
          showToast({
            id: 'waitlist',
            kind: 'success',
            title: t("You're on the list!"),
            description: t("We'll email you as soon as the notarized macOS build is ready."),
            duration: 6000,
          });
        } else if (res.status === 409) {
          setStatus('This email is already on the Early Access list. We will be in touch.', 'info');
          setSubmit('✓ Already on the list', 'done');
          showToast({
            id: 'waitlist',
            kind: 'info',
            title: t('Already on the list'),
            description: t('This email is already registered — we will be in touch.'),
            duration: 5000,
          });
        } else if (res.status === 429) {
          setStatus('Too many attempts. Please try again in a few minutes.', 'error');
          setSubmit('Join Early Access', 'idle');
          showToast({
            id: 'waitlist',
            kind: 'warning',
            title: t('Too many attempts'),
            description: t('Please wait a few minutes and try again.'),
            duration: 5000,
          });
        } else {
          setStatus(`Could not submit right now. Email ${contact} and we will add you manually.`, 'error');
          setSubmit('Join Early Access', 'idle');
          showToast({
            id: 'waitlist',
            kind: 'error',
            title: t("Couldn't submit your email"),
            description: t(`Please try again, or email ${contact} and we will add you manually.`),
            duration: 7000,
          });
        }
      } catch {
        setStatus(`Network error. Email ${contact} and we will add you manually.`, 'error');
        setSubmit('Join Early Access', 'idle');
        showToast({
          id: 'waitlist',
          kind: 'error',
          title: t('Network error'),
          description: t(`Check your connection and try again, or email ${contact}.`),
          duration: 7000,
        });
      } finally {
        if (submitBtn.dataset.state !== 'done') submitBtn.disabled = false;
      }
      return;
    }

    const subject = encodeURIComponent('HighlightMoment macOS Early Access Request');
    const body = encodeURIComponent(
      `Hi HighlightMoment team,\n\nPlease add ${email} to the macOS Early Access waitlist.\n\nCamera I use: (iPhone / DJI Action / GoPro)\n`
    );
    window.location.href = `mailto:${contact}?subject=${subject}&body=${body}`;
    setStatus(`Opening your email app to send the Early Access request to ${contact}.`, 'hint');
    showToast({
      id: 'waitlist',
      kind: 'info',
      title: t('Opening your email app'),
      description: t(`Send the request to ${contact} to finish joining Early Access.`),
      duration: 5000,
    });
  });
}
