// TODO: 使用するGCPプロジェクトIDを指定
project_id = ""

// ★ 自分の名前に書き換えること
user_name = "yamada-taro"

// Cloud SQL のパスワード(第4回と同じく自分の名前)
// configure.py が user_name と同じ値を入れる
db_password = ""

// subnet
subnet_public_cidr  = "172.16.0.0/24"
subnet_private_cidr = "172.16.10.0/24"

// 勉強会で共有するCloud DNSのゾーン名（ドメイン名ではない）
dns_zone_name = "infra-study-gcp"
