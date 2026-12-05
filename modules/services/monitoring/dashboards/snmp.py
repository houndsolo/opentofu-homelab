"""Interface throughput from snmp_exporter's if_mib, built by custom.py."""
from custom import (Board, dashboard, mapping, organize, override, q, query_var, stat,
                    state_timeline, steps, table, timeseries)
from theme import ACCENT, ACCENT2, OK, WARN, WARN_HIGH, ERROR, MUTED_DIM, TEXT_MUTED

JOBS = 'snmp-fs-switches|snmp-mikrotik-access|snmp-spines|snmp-wlc|snmp-mikrotik-hr'
BASE = f'job=~"{JOBS}"'
SEL = BASE + ',host=~"${device:regex}",ifIndex=~"${interface:regex}"'
LEGEND = '{{host}} · {{ifName}} · {{ifAlias}}'
SNMP_LINK = {"type": "dashboards", "tags": ["snmp"], "asDropdown": True,
             "title": "SNMP dashboards", "includeVars": True, "keepTime": True}


def rate(metric):
    return f'rate({metric}{{{SEL}}}[$__rate_interval])'


def throughput():
    b = Board()
    incoming, outgoing = rate('ifHCInOctets') + ' * 8', rate('ifHCOutOctets') + ' * 8'
    # ifSpeed saturates at 2^32-1 on fast links. Prefer valid ifHighSpeed (Mbit/s),
    # falling back to nonzero, unsaturated ifSpeed. Unknown speeds stay unknown.
    speed = (f'((ifHighSpeed{{{SEL}}} > 0) * 1000000 or on(host, instance, ifIndex) '
             f'(ifSpeed{{{SEL}}} > 0 and ifSpeed{{{SEL}}} < 4294967295))')
    colors = [override('.* · in$', {'color': {'mode': 'fixed', 'fixedColor': ACCENT2}}, regex=True),
              override('.* · out$', {'color': {'mode': 'fixed', 'fixedColor': ACCENT}}, regex=True)]
    b.add(timeseries('Interface throughput', [q(incoming, LEGEND + ' · in'),
                                             q(f'-({outgoing})', LEGEND + ' · out')],
                     unit='bps', overrides=colors, desc='Ingress above zero; egress below zero. Device perspective.'), 24, 10)
    b.add(timeseries('Link utilisation', [
        q(f'100 * ({incoming}) / on(host, instance, ifIndex) {speed}', LEGEND + ' · in'),
        q(f'100 * ({outgoing}) / on(host, instance, ifIndex) {speed}', LEGEND + ' · out')],
        unit='percent', min_=0, overrides=colors,
        thresholds=steps((OK, None), (WARN, 70), (ERROR, 90)),
        desc='Each full-duplex direction divided by link speed. ifHighSpeed preferred on fast links; '
             'ifSpeed fallback. Zero/unknown speed omitted.'), 12, 9)
    b.add(state_timeline('Operational status', [q(f'ifOperStatus{{{SEL}}}', LEGEND)],
        mappings=mapping(**{'1': ('Up', OK), '2': ('Down', ERROR), '3': ('Testing', WARN),
                            '4': ('Unknown', TEXT_MUTED), '5': ('Dormant', WARN),
                            '6': ('Not present', TEXT_MUTED), '7': ('Lower layer down', ERROR)})), 12, 9)
    for title, metrics in [('Errors', ('ifInErrors', 'ifOutErrors')),
                           ('Discards', ('ifInDiscards', 'ifOutDiscards'))]:
        b.add(timeseries(title, [q(rate(metrics[0]), LEGEND + ' · in'),
                                q(rate(metrics[1]), LEGEND + ' · out')], unit='pps', min_=0,
                         overrides=colors, desc='Counter rates per second; both directions positive.'), 12, 8)
    links = [{'title': title, 'url': f'/d/{uid}?var-instance=${{__field.labels.instance}}'
              '&var-ifName=${__data.fields.Interface}&${__url_time_range}'}
             for title, uid in [('Device summary', 'snmp-device-summary'),
                                ('Interface detail', 'snmp-interface-detail'), ('MikroTik', 'mikrotik-snmp')]]
    b.add(table('Busiest interfaces', [q(f'topk($top, ({incoming}) + ({outgoing}))', table=True)],
        unit='bps', sort='Total bps', desc_sort=True,
        desc='Instant ranking by ingress + egress bps over the rate interval, within the selected interfaces.',
        transformations=[organize(exclude=['Time', '__name__', 'job', 'ifIndex'],
                                  rename={'host': 'Device', 'ifName': 'Interface', 'ifAlias': 'Alias',
                                          'ifDescr': 'Description', 'Value': 'Total bps'})],
        overrides=[override('Total bps', {'links': links}),
                   override('instance', {'custom.hidden': True})]), 24, 9)
    device = query_var('device', 'Device', f'label_values(ifHCInOctets{{{BASE}}}, host)')
    interface = query_var('interface', 'Interface', '')
    # A synthetic display label also covers empty aliases and makes names visible.
    query = (f'query_result(label_join(count by (ifIndex, ifName, ifAlias) '
             f'(ifHCInOctets{{{BASE},host=~"${{device:regex}}"}}), "display", " · ", "ifName", "ifAlias"))')
    interface.update(query={'query': query, 'refId': 'PrometheusVariableQueryEditor-VariableQuery'},
                     definition=query, regex='/display="(?<text>[^"]*)".*ifIndex="(?<value>[^"]*)"/')
    top = {'name': 'top', 'label': 'Top N', 'type': 'custom', 'query': '5,10,20,50',
           'current': {'text': '10', 'value': '10'}, 'options': [], 'multi': False, 'includeAll': False}
    return dashboard('snmp-throughput', 'SNMP interface throughput',
        'Interface traffic, link utilisation, errors and operational state. Interface indices are local '
        'to each device; when selecting several devices, selected indices apply to each device.',
        b, tags=['snmp', 'network'], variables=[device, interface, top], extra_links=[SNMP_LINK])



# --- CRS317 MLAG pair: the homepage row (custom.overview) ----------------------------------------
# Job snmp-mikrotik-access walks only the CRS317 pair, m317-1 (10.5.0.3) and m317-2 (10.5.0.4). Per-switch
# series are keyed by instance: the host label was crossed for part of 2026-11/12.
MLAG_JOB = 'job="snmp-mikrotik-access"'
MLAG_PEER = MLAG_JOB + ', ifName="m317-bond"'
# Host bond pN-bond = sfp-sfpplusN on both switches, one leg each. greatfox is often off on purpose.
MLAG_HOSTS = [('fichina', 1), ('macbeth', 2), ('titania', 3), ('zoness', 4), ('fortuna', 5), ('eldarad', 6),
              ('venom', 7), ('greatfox', 9), ('pbs', 10)]
MLAG_NODE_PORTS = MLAG_JOB + ', ifName=~"sfp-sfpplus([1-9]|10)"'
MLAG_DASH = '/d/mikrotik-snmp/mikrotik-monitoring?${__url_time_range}'
# Peer link (in + out): green while idle, red from the MLAGPeerLinkBusy alert's 500 Mbit/s.
MLAG_PEER_STEPS = steps((OK, None), (WARN, 50e6), (ERROR, 500e6))
LEGS_MAP = mapping(**{'0': ('DOWN', ERROR), '1': ('1 LEG', WARN_HIGH), '2': ('2/2', OK)})
GREATFOX_LEGS_MAP = mapping(**{'0': ('off', MUTED_DIM), '1': ('1 LEG', WARN_HIGH), '2': ('2/2', OK)})


def mlag_peer_bps(window):
    """m317-bond traffic in + out per switch, bit/s. Both ends see the same link: take max(), not sum()."""
    return (f'max(sum by (instance) (rate(ifHCInOctets{{{MLAG_PEER}}}{window}) '
            f'+ rate(ifHCOutOctets{{{MLAG_PEER}}}{window}))) * 8')


def overview_row(b):
    links = [('Mikrotik monitoring', MLAG_DASH)]
    b.add(stat('MLAG peer link', [q(mlag_peer_bps('[5m]'), 'm317-bond', instant=True)], unit='bps',
               thresholds=MLAG_PEER_STEPS, links=links,
               desc='Traffic on the CRS317 peer link m317-bond (sfp-sfpplus14-16), in + out, last 5 min. Since MLAG '
                    'it idles at ~4 kbit/s (before: ~200 Mbit/s average, 2 Gbit/s peaks). Sustained traffic means a '
                    'host bond lost a leg or an LACP aggregator split: check the legs tile. Yellow from 50 Mbit/s, '
                    'red from 500 Mbit/s (alert MLAGPeerLinkBusy after 10 min).'), 4, 6)
    ts = timeseries('MLAG peer link, 7 days', [q(mlag_peer_bps('[$__rate_interval]'), 'm317-bond in + out')],
                    unit='bps', fill=15, calcs=('mean', 'max', 'lastNotNull'), legend='list',
                    thresholds=MLAG_PEER_STEPS, links=links,
                    desc='m317-bond in + out, always the last 7 days, log scale: the drop to ~4 kbit/s is the MLAG '
                         'cutover. Dashed lines: 50 Mbit/s and 500 Mbit/s.')
    ts['timeFrom'] = '7d'
    ts['fieldConfig']['defaults']['custom'].update(
        thresholdsStyle={'mode': 'dashed'}, scaleDistribution={'type': 'log', 'log': 10})
    b.add(ts, 7, 6)
    b.add(stat('MLAG legs up per host', [
        q(f'sum(ifOperStatus{{{MLAG_JOB}, ifName="sfp-sfpplus{port}"}} == bool 1) or vector(0)', name, instant=True)
        for name, port in MLAG_HOSTS],
        text_mode='value_and_name', mappings=LEGS_MAP, thresholds=steps((ERROR, None), (WARN_HIGH, 1), (OK, 2)),
        text_size=(11, 14), links=links,
        overrides=[override('greatfox', {'mappings': GREATFOX_LEGS_MAP,
                                         'thresholds': steps((MUTED_DIM, None), (WARN_HIGH, 1), (OK, 2))})],
        desc='Member ports oper-up per host bond across both CRS317s (pN-bond = sfp-sfpplusN on m317-1 and '
             'm317-2); 2/2 expected. 1 LEG = the host runs on one switch and its traffic to hosts behind the other '
             'crosses the peer link (alert MLAGHostBondOneLeg after 10 min). Link state only, not LACP '
             'membership. greatfox is often powered off on purpose: off is grey. If one switch stops answering '
             'SNMP every host reads 1 LEG.'), 9, 6)
    b.add(stat('Node-port errors', [
        q(f'sum(increase(mtxrInterfaceStatsTxDrop{{{MLAG_NODE_PORTS}}}[1h])) or vector(0)', 'TX drops/h', instant=True),
        q(f'sum(increase(mtxrInterfaceStatsRxFCSError{{{MLAG_NODE_PORTS}}}[1h])) or vector(0)', 'FCS errors/h',
          instant=True)],
        text_mode='value_and_name', decimals=0, color_mode='value', links=links,
        overrides=[override('TX drops/h', {'thresholds': steps((OK, None), (WARN_HIGH, 50000))}),
                   override('FCS errors/h', {'thresholds': steps((OK, None), (WARN_HIGH, 50))})],
        desc='Host ports sfp-sfpplus1-10 of both CRS317s, last hour. TX drops = egress microburst drops (baseline '
             'since MLAG ~2-12k/h, ~0.02 %); FCS = bad frames received (cable/DAC; baseline 2-7/h on m317-2 '
             'sfp6, eldarad).'), 4, 6)


DASHBOARDS = {'Network/snmp-throughput.json': throughput}
