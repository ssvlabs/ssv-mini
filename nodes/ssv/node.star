utils = import_module("../../utils/utils.star")
constants = import_module("../../utils/constants.star")

SSV_API_PORT = 9232
SSV_API_PORT_NAME = "api"

SSV_METRICS_PORT_NAME = "metrics"
SSV_METRICS_PORT = 9240

def generate_config(
        plan,
        index,
        consensus_client,
        execution_client,
        operator_private_key,
        enr,
        is_exporter,
        args,
):
    boole_epoch = args.get("boole_epoch", constants.BOOLE_DORMANT_EPOCH)
    network_params = args["network"].get("network_params", {})
    glamsterdam_epoch = ssv_glamsterdam_epoch(args, network_params)
    discovery = "mdns" if enr == "" else "discv5"

    # Prepare data for the template. The hive simulator renders the same template from its own copy of this
    # data (ssvConfigData in hive/simulators/ssv/ssv.go): give a field you add here a value there too, or hive
    # fails as the SSV nodes start. `go test` in hive/simulators/ssv, which CI runs on every PR, checks for that.
    data = struct(
        LogLevel="debug",
        LogFormat="json",
        DBPath="./data/db/{}/".format(index),
        BeaconNodeAddr=consensus_client,
        ETH1Addr=execution_client,
        Network="local-testnet", #if not set - default to "mainnet"
        NetworkName="testnet",  #relevant for interop with Anchor, otherwise getting mismatched subnets starting with Boole
        DomainType="0x00000000",
        NextDomainType="0x00000001",  #Boole specific, inert otherwise; deviates from SIPs but required for interop with Anchor
        RegistrySyncOffset="1",
        RegistryContractAddr=constants.SSV_NETWORK_PROXY_CONTRACT,
        OperatorPrivateKey=operator_private_key,
        DiscoveryProtocolID = "0x737376647635", # ssvdv5
        Discovery=discovery,
        ENR=enr,
        ExporterEnabled=is_exporter,
        # archive (not standard) also registers /v1/exporter/traces/* — the committee duty traces the
        # aetheria (boole) Step 12 reads; standard mode wouldn't. Inert for operator nodes (ExporterEnabled=False).
        ExporterMode="archive" if is_exporter else "standard",
        SSVAPIPort=SSV_API_PORT,
        MetricsAPIPort=SSV_METRICS_PORT,
        EnableTraces=True,
        BooleEpoch=boole_epoch,
        GlamsterdamScheduled=glamsterdam_epoch != None,
        GlamsterdamEpoch=glamsterdam_epoch if glamsterdam_epoch != None else 0,
        # The share proofs of possession sign the chain ID, so the node needs it once the fork is scheduled.
        ChainID=int(network_params.get("network_id", "3151908")),
    )

    ssv_config_template = read_file("config.yml.tmpl")
    file_name = "ssv-config-{}.yaml".format(index)

    # Render the template into a file artifact
    rendered_artifact = plan.render_templates(
        {
            file_name: utils.new_template_and_data(ssv_config_template, data),
        },
        name=file_name,
        description="Rendering SSV node {} config".format(index),
    )

    return rendered_artifact

def ssv_glamsterdam_epoch(args, network_params):
    """The SSV Glamsterdam fork epoch from the ssv_glamsterdam_epoch param, or None (unscheduled).

    The fork (share proof of possession + gossip message id v2) activates with Ethereum's Gloas fork on the live
    networks. The param is an epoch, "gloas" for network.network_params.gloas_fork_epoch, or null (the default).
    """
    value = args.get("ssv_glamsterdam_epoch", None)
    if value == None:
        return None
    if value == "gloas":
        value = network_params.get("gloas_fork_epoch", None)
        if value == None:
            fail("ssv_glamsterdam_epoch: gloas needs network.network_params.gloas_fork_epoch")
    epoch = int(value)
    if epoch < 0:
        fail("ssv_glamsterdam_epoch must be a non-negative epoch, got {}".format(value))
    return epoch

SSV_CONFIG_DIR_PATH_ON_SERVICE = "/ssv-config"

def get_service_config(index, config_artifact, image):
    """Returns a ServiceConfig for an SSV node without starting it (for use with plan.add_services)."""
    config_path = "{}/ssv-config-{}.yaml".format(SSV_CONFIG_DIR_PATH_ON_SERVICE, index)

    return ServiceConfig(
        image=image,
        entrypoint=[
            "make",
            "BUILD_PATH=/go/bin/ssvnode",
            "start-node",
        ],
        ports={
            SSV_API_PORT_NAME: PortSpec(
                number=SSV_API_PORT,
                transport_protocol="TCP",
                application_protocol="http",
            ),
            SSV_METRICS_PORT_NAME: PortSpec(
                number=SSV_METRICS_PORT,
                transport_protocol="TCP",
                application_protocol="http",
            ),
        },
        env_vars={
            "CONFIG_PATH": config_path,
            # Advertise the container's IP. Left unset, the image's start-node target fills HOST_ADDRESS with the
            # host's public IP (an OpenDNS lookup), which no node in the enclave can dial, so under discv5 (a mixed
            # SSV + Anchor committee) the SSV nodes never connect to each other and all their traffic relays
            # through Anchor.
            "HOST_ADDRESS": constants.PRIVATE_IP_PLACEHOLDER,
            "OTEL_EXPORTER_OTLP_TRACES_PROTOCOL": "grpc",
            "OTEL_EXPORTER_OTLP_TRACES_ENDPOINT": "http://alloy:4317",
        },
        files={
            SSV_CONFIG_DIR_PATH_ON_SERVICE: config_artifact,
        },
        private_ip_address_placeholder=constants.PRIVATE_IP_PLACEHOLDER,
    )
