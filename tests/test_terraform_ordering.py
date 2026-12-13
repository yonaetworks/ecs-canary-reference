"""Ordering checks that terraform test cannot express, read from `terraform graph`.

Needs terraform on PATH and `terraform init -backend=false` done in envs/spike.
"""

import pathlib
import re
import shutil
import subprocess
from collections import defaultdict, deque

import pytest

ROOT = pathlib.Path(__file__).resolve().parents[1]
# "(expand)" is dropped so a resource keeps one name; "(close)" nodes stay
# distinct, because merging a module's open and close nodes invents paths.
EDGE = re.compile(r'"\[root\] ([^"]+?)(?: \(expand\))?" -> "\[root\] ([^"]+?)(?: \(expand\))?"')


def graph(env: str) -> dict[str, set[str]]:
    out = subprocess.run(
        ["terraform", "graph", "-type=plan"],
        cwd=ROOT / "envs" / env,
        check=True,
        capture_output=True,
        encoding="utf-8",
    ).stdout
    edges = defaultdict(set)
    for a, b in EDGE.findall(out):
        edges[a].add(b)
    return edges


def depends_on(edges: dict[str, set[str]], start: str, target: str) -> bool:
    seen, queue = {start}, deque([start])
    while queue:
        node = queue.popleft()
        if node == target:
            return True
        for nxt in edges.get(node, ()):
            if nxt not in seen:
                seen.add(nxt)
                queue.append(nxt)
    return False


@pytest.mark.skipif(shutil.which("terraform") is None, reason="terraform not installed")
def test_service_waits_for_the_capacity_provider_association():
    edges = graph("spike")
    assert depends_on(
        edges,
        "module.service.aws_ecs_service.this",
        "module.cluster.aws_ecs_cluster_capacity_providers.this",
    ), "the ECS service must be created after the capacity provider is attached to the cluster"


@pytest.mark.skipif(shutil.which("terraform") is None, reason="terraform not installed")
@pytest.mark.parametrize("service", ["module.nonprod.aws_ecs_service.this", "module.prod.aws_ecs_service.this"])
def test_lab_services_wait_for_the_capacity_provider_association(service):
    assert depends_on(graph("lab"), service, "module.cluster.aws_ecs_cluster_capacity_providers.this")


@pytest.mark.skipif(shutil.which("terraform") is None, reason="terraform not installed")
def test_graph_parser_sees_known_edges():
    # Positive control: an edge that exists today must be found, so an empty
    # parse cannot pass the test above by accident.
    edges = graph("spike")
    assert depends_on(
        edges,
        "module.cluster.aws_ecs_cluster_capacity_providers.this",
        "module.cluster.aws_ecs_cluster.this",
    )
