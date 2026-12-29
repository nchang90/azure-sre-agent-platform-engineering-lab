"use strict";

const products = [
  { sku: "trail-pack", name: "Trail backpack", price: 89 },
  { sku: "camp-stove", name: "Camping stove", price: 54 },
  { sku: "rain-shell", name: "Rain jacket", price: 120 }
];

const result = document.getElementById("result");

// Returns the HTTP status, or 0 when the app can't be reached.
async function placeOrder(sku) {
  try {
    const response = await fetch("/api/orders", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ customerId: "learner", sku, quantity: 1 })
    });
    return response.status;
  } catch {
    return 0;
  }
}

function show(message, failed) {
  result.textContent = message;
  result.classList.toggle("error", failed);
}

async function whileDisabled(action) {
  const buttons = document.querySelectorAll("button");
  buttons.forEach((button) => { button.disabled = true; });
  try {
    await action();
  } finally {
    buttons.forEach((button) => { button.disabled = false; });
  }
}

async function placeOne(product) {
  show(`Ordering ${product.name}...`, false);
  const status = await placeOrder(product.sku);
  if (status === 200) {
    show(`Order confirmed: ${product.name} (HTTP 200)`, false);
  } else {
    show(`Order failed: ${product.name} (${status ? `HTTP ${status}` : "no response"})`, true);
  }
}

async function placeMany(total) {
  let failed = 0;
  for (let sent = 1; sent <= total; sent++) {
    if (await placeOrder(products[0].sku) !== 200) failed++;
    show(`${sent} of ${total} sent: ${sent - failed} confirmed, ${failed} failed`, failed > 0);
  }
}

for (const product of products) {
  const card = document.createElement("article");
  card.className = "card";
  const name = document.createElement("h2");
  name.textContent = product.name;
  const price = document.createElement("p");
  price.className = "meta";
  price.textContent = `$${product.price.toFixed(2)}`;
  const button = document.createElement("button");
  button.type = "button";
  button.textContent = "Place order";
  button.setAttribute("aria-label", `Place order: ${product.name}`);
  button.addEventListener("click", () => whileDisabled(() => placeOne(product)));
  card.append(name, price, button);
  document.getElementById("products").append(card);
}

document.getElementById("bulk").addEventListener("click", () => whileDisabled(() => placeMany(20)));
