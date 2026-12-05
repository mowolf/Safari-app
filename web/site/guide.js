"use strict";

const scriptURL = new URL(document.currentScript.src);
const params = new URLSearchParams(location.search);
const taxonID = params.get("id") ?? "";
const title = document.getElementById("animal-name");
const openAnimal = document.getElementById("open-animal");
const availability = document.getElementById("availability");

if (openAnimal && /^[1-9][0-9]{0,9}$/.test(taxonID)) {
  const name = params.get("name")?.trim().slice(0, 160);
  if (name && title) {
    title.textContent = name;
    document.title = `${name} · Animal Guide`;
  }
  openAnimal.href = `animalguide://animal/${taxonID}`;
  openAnimal.hidden = false;
  if (availability) availability.hidden = false;
}

fetch(new URL("distribution.json", scriptURL))
  .then(response => response.ok ? response.json() : {})
  .then(({ installURL }) => {
    if (!installURL) return;
    const url = new URL(installURL);
    if (url.protocol !== "https:" || !["apps.apple.com", "testflight.apple.com"].includes(url.hostname)) return;
    const install = document.getElementById("install");
    install.href = url.href;
    install.textContent = url.hostname === "testflight.apple.com" ? "Join the TestFlight beta" : "View in the App Store";
    install.hidden = false;
    const note = document.getElementById("install-note");
    if (note && !openAnimal?.hidden) note.hidden = false;
    if (availability) availability.hidden = true;
  })
  .catch(() => { /* The in-app link works even if the install information cannot load. */ });
