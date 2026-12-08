const { setCorsHeaders, getMasterCouponsCatalog } = require('../lib/lg_engine');

module.exports = async function handler(req, res) {
  setCorsHeaders(res);
  if (req.method === 'OPTIONS') return res.status(204).end();
  const mc = getMasterCouponsCatalog();
  return res.status(200).json(mc.rawObj || {});
};
