// Fills the catalog through the public API, as an operator would. The seed Job
// runs it twice: STEP=register, then STEP=products once the user is an
// administrator. Safe to run again: products are found by SKU.
import http from 'k6/http';
import { fail } from 'k6';

const api = `${__ENV.BASE_URL}/api/v1`;
const origin = __ENV.ORIGIN;
const catalogs = [open('./catalog.v1.json'), open('./catalog.long.json')];

export const options = { vus: 1, iterations: 1, setupTimeout: '2m' };

function call(method, path, body, token, accepted) {
  const headers = { 'Content-Type': 'application/json', Origin: origin, 'X-CSRF-Protection': '1' };
  if (token) headers.Authorization = `Bearer ${token}`;
  const response = http.request(method, api + path, body === null ? null : JSON.stringify(body), { headers });
  // Never log a body: it can hold a token.
  if (!accepted.includes(response.status)) fail(`${method} ${path}: status ${response.status} ${response.error}`);
  return response;
}

function register() {
  const response = call('POST', '/auth/register', {
    first_name: 'Lab', last_name: 'Operator', email: __ENV.ADMIN_EMAIL, password: __ENV.ADMIN_PASSWORD,
  }, null, [201, 409]);
  console.log(response.status === 201 ? 'operator registered' : 'operator already registered');
}

function products() {
  const token = call('POST', '/auth/login', { email: __ENV.ADMIN_EMAIL, password: __ENV.ADMIN_PASSWORD }, null, [200])
    .json('access_token');

  const existing = {};
  for (let offset = 0, page; offset === 0 || page.length === 100; offset += 100) {
    page = call('GET', `/admin/products?limit=100&offset=${offset}`, null, token, [200]).json();
    for (const product of page) existing[product.sku] = product;
  }

  let created = 0;
  const wanted = catalogs.flatMap((text) => JSON.parse(text).products);
  for (const item of wanted) {
    let product = existing[item.sku];
    if (!product) {
      const input = {
        sku: item.sku, name: item.name, description: item.description, unit_price_cents: item.unit_price_cents,
      };
      if (item.image) input.image_url = `${origin}/fixtures/v1/${item.image}`;
      product = call('POST', '/admin/products', input, token, [201]).json();
      created += 1;
    }
    // These two also finish the work of a run that was interrupted.
    if (product.available_quantity === 0 && item.quantity_on_hand > 0) {
      call('PATCH', `/admin/products/${product.id}/inventory`, { delta: item.quantity_on_hand }, token, [200]);
    }
    if (product.is_active && !item.is_active) {
      call('DELETE', `/admin/products/${product.id}`, null, token, [204]);
    }
  }
  console.log(`catalog ready: ${wanted.length} products, ${created} created`);
}

// In setup, because a failure there makes k6 exit with an error.
export function setup() {
  if (__ENV.STEP === 'register') register();
  else if (__ENV.STEP === 'products') products();
  else fail('STEP must be register or products');
}

export default function () {}
