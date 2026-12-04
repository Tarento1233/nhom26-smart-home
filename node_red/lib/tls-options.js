'use strict';
const fs=require('node:fs');
const path=require('node:path');
const tls=require('node:tls');
// Shared certificate for this local lab host only. No plaintext fallback.
function loadTlsOptions(config){
  const dir=config.mqtt.tlsDir;
  const options={key:fs.readFileSync(path.join(dir,'broker-key.pem')),
    cert:fs.readFileSync(path.join(dir,'broker-cert.pem')),
    minVersion:'TLSv1.2',requestCert:false};
  tls.createSecureContext(options);
  return options;
}
module.exports={loadTlsOptions};
