{
  buildGoModule,
  fetchzip,
}:
buildGoModule {
  pname = "terraform-provider-netbird";
  version = "0.0.11-private";
  src = fetchzip {
    url = "https://codeload.github.com/kahlstrm/terraform-provider-netbird/tar.gz/be4fed82a5ec641b3ce41137ec14b18443a7b3aa";
    extension = "tar.gz";
    hash = "sha256-G4HtXBirqgyio+IzfGl9a05uqVzRdXvPrcqoms1ErjY=";
  };
  vendorHash = "sha256-gjnpw6m+rkBlnySOtAIzI5rwDipJg9RI826ijqalJDc=";
  subPackages = [
    "."
    "internal/provider"
  ];
}
