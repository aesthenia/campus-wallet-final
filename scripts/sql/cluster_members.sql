-- B1/B6: which YugabyteDB nodes are currently members of the cluster
SELECT host, port, node_type, cloud, region, zone
FROM yb_servers()
ORDER BY host;
