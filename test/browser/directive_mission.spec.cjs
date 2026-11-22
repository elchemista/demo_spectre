const {test, expect} = require('@playwright/test');

async function mailbox(request) {
  const response = await request.get('/dev/mailbox/json');
  expect(response.ok()).toBe(true);
  return (await response.json()).data;
}

test('Directive saves a draft and delivers it after separate GAM decisions', async ({page, request}) => {
  await page.goto('/');
  await expect(page.locator('#visit-site')).toBeEnabled();
  const mission = page.locator('#mission-send');
  test.skip(await mission.count() === 0, 'Run with SPECTRE_LOCAL_DEPS=1 to enable Directive 0.2.0.');

  const before = await mailbox(request);
  const consent = page.locator('#pending-requests [data-skill=directive][data-status=foreground]');
  const draft = page.locator('#mailbox article[data-kind=draft]');
  const delivery = page.locator('#mailbox article[data-kind=effect]');

  await mission.click();
  await expect(consent).toContainText('save_draft');
  await expect(consent).toContainText('hello@atelier.example');
  await expect(draft).toHaveCount(0);
  await expect(delivery).toHaveCount(0);
  const saveRef = await consent.getAttribute('data-presentation-ref');

  await page.locator('#agent-status').click();
  await expect(page.locator('#messages .from-agent .message-body').filter({hasText: 'Agente disponibile'})).toBeVisible();
  await expect(consent).toHaveAttribute('data-presentation-ref', saveRef);
  await consent.getByRole('button', {name: 'Confermo'}).click();

  await page.locator('#tab-mailbox').click();
  await expect(draft).toContainText('hello@atelier.example');
  await expect(consent).toContainText('send_draft');
  expect(await consent.getAttribute('data-presentation-ref')).not.toBe(saveRef);
  await expect(delivery).toHaveCount(0);
  expect(await mailbox(request)).toHaveLength(before.length);

  await consent.getByRole('button', {name: 'Confermo'}).click();
  await expect(delivery).toHaveCount(1);
  await expect(delivery).toContainText('hello@atelier.example');
  await expect(page.locator('#dev-mailbox-link')).toHaveAttribute('href', '/dev/mailbox');

  const previousIds = new Set(before.map(message => message.headers['Message-ID']));
  const messages = await mailbox(request);
  const sent = messages.filter(message => !previousIds.has(message.headers['Message-ID']));
  expect(sent).toHaveLength(1);
  expect(sent[0].to.join(' ')).toContain('hello@atelier.example');
  expect(sent[0].text_body).not.toBe('');
  await expect(consent).toHaveCount(0);
  await expect(page.locator('#session-error')).toHaveCount(0);
});
