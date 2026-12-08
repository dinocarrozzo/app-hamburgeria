// Utilità solo per i test: genera una coppia di chiavi RSA effimera (mai su disco).
export function toPem(der: ArrayBuffer): string {
  const b64 = btoa(String.fromCharCode(...new Uint8Array(der)));
  const lines = b64.match(/.{1,64}/g)!.join('\n');
  return `-----BEGIN PRIVATE KEY-----\n${lines}\n-----END PRIVATE KEY-----\n`;
}

export async function makeKeyPair() {
  const kp = await crypto.subtle.generateKey(
    { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' },
    true,
    ['sign', 'verify'],
  );
  const pem = toPem(await crypto.subtle.exportKey('pkcs8', kp.privateKey));
  return { publicKey: kp.publicKey, pem };
}

export async function makeServiceAccount() {
  const { publicKey, pem } = await makeKeyPair();
  return {
    publicKey,
    serviceAccount: { client_email: 'svc@proj-test.iam.gserviceaccount.com', private_key: pem, project_id: 'proj-test' },
  };
}
