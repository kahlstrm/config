# External authentication trusts requests reaching the app. Keep the
# listener local to the host running the authenticating proxy.
{
  settings.auth.method = "External";
  settings.server.bindaddress = "127.0.0.1";
}
