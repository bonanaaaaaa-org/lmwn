// CloudFront Function (cloudfront-js-2.0) on the web app's viewer requests
// (infra/aws/cloudfront.tf): the SPA rewrite web/firebase.json gives Firebase
// Hosting. A path whose last segment has no file extension (/, /guides/<id>)
// gets /index.html; a file path is served as is, so a missing /assets/ file
// stays a 404 rather than an immutably cached page. (Firebase serves a file
// before it rewrites; S3 can't, so routes are told apart by their extension.)
function handler(event) {
  var request = event.request;
  var uri = request.uri;
  if (uri.indexOf("/assets/") === 0) {
    return request;
  }
  var last = uri.substring(uri.lastIndexOf("/") + 1);
  if (last.indexOf(".") === -1) {
    request.uri = "/index.html";
  }
  return request;
}
