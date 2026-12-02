'use strict';
document.querySelector('#print-report')?.addEventListener('click', async () => {
  const images = [...document.querySelectorAll('img')];
  await Promise.all(images.map(img => {
    if (img.complete) return Promise.resolve();
    return new Promise(resolve => {
      img.addEventListener('load', resolve, { once: true });
      img.addEventListener('error', resolve, { once: true });
    });
  }));
  window.print();
});
