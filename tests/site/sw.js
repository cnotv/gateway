// An app that answers for every page, as an installable one does.
addEventListener('install', () => skipWaiting())
addEventListener('fetch', (event) => {
  if (event.request.mode === 'navigate' && new URL(event.request.url).pathname.startsWith('/__compare/')) {
    event.respondWith(new Response('The app took the page over'))
  }
})
