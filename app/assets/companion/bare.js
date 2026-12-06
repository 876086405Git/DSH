// `?bare=1`: the model alone on a see-through page, without her room (the
// tavern's visual novel draws its own scene behind). Set before the page draws,
// so the room never shows; stage.css does the rest.
// `?backdrop=custom`: Flutter draws the user's chosen room backdrop behind her.
(() => {
  const params = new URLSearchParams(location.search);
  if (params.get('bare') === '1') document.documentElement.dataset.bare = '1';
  if (params.get('backdrop') === 'custom') document.documentElement.dataset.backdrop = 'custom';
})();
