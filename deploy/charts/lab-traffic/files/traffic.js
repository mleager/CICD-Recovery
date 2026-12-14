// Steady shopping traffic (RELEASE_STRATEGY.md, Lab traffic). One pod sends 5
// requests per second: 45% product lists, 50% product details, 5% cart writes.
import http from 'k6/http';
import exec from 'k6/execution';
import { fail } from 'k6';

const api = `${__ENV.BASE_URL}/api/v1`;
const guestCookie = '__Secure-ecom_guest';
const writeHeaders = { 'Content-Type': 'application/json', Origin: __ENV.ORIGIN, 'X-CSRF-Protection': '1' };
const searches = ['lamp', 'backpack', 'mug', 'bottle', 'blue', 'steel'];

const steady = { executor: 'constant-arrival-rate', timeUnit: '4s', duration: '8760h', maxVUs: 50 };

export const options = {
  // Kubernetes balances connections, not requests. With connections kept open, a
  // new canary pod would get next to no traffic.
  noConnectionReuse: true,
  // Fewer than the default, so each series in Prometheus is one kind of request.
  systemTags: ['name', 'method', 'status', 'error_code', 'expected_response'],
  scenarios: {
    browse: { ...steady, exec: 'browse', rate: 19, preAllocatedVUs: 10 },
    // 15 a minute. The app allows 30 guest writes a minute per client address.
    cart: { ...steady, exec: 'cart', rate: 1, preAllocatedVUs: 2 },
  },
};

const pick = (list) => list[Math.floor(Math.random() * list.length)];

export function setup() {
  const list = http.get(`${api}/products?limit=100`, { tags: { name: 'setup' } });
  if (list.status !== 200) fail(`product list: status ${list.status} ${list.error}`);
  const products = list.json();
  if (products.length === 0) fail('the catalog is empty; run make lab-up');

  // One session per pod: the app allows 5 new ones an hour per client address.
  const session = http.post(`${api}/guest/session`, null, {
    headers: { Origin: __ENV.ORIGIN, 'X-CSRF-Protection': '1' }, tags: { name: 'setup' },
  });
  if (session.status !== 201) fail(`guest session: status ${session.status} ${session.error}`);

  return {
    ids: products.map((product) => product.id),
    inStock: products.filter((product) => product.available_quantity > 0).map((product) => product.id),
    guest: session.cookies[guestCookie][0].value,
  };
}

// The database was replaced. Stop: Kubernetes restarts the container, which
// reads the new catalog.
function gone(what) {
  exec.test.abort(`${what} no longer exists`);
}

export function browse(data) {
  if (Math.random() < 45 / 95) {
    const query = Math.random() < 0.5 ? `q=${pick(searches)}` : `limit=20&offset=${pick([0, 20, 40])}`;
    http.get(`${api}/products?${query}`, { tags: { name: 'product list' } });
  } else {
    const response = http.get(`${api}/products/${pick(data.ids)}`, { tags: { name: 'product detail' } });
    if (response.status === 404) gone('a product');
  }
}

export function cart(data) {
  const response = http.post(`${api}/guest/cart/items`, JSON.stringify({ product_id: pick(data.inStock), quantity: 1 }), {
    headers: { ...writeHeaders, Cookie: `${guestCookie}=${data.guest}` }, tags: { name: 'cart add' },
  });
  if (response.status === 401) gone('the guest session');
}
