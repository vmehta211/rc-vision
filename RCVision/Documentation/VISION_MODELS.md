# Open-source segmentation candidates

This is a source/license/runtime review, not a measured model comparison. No model weights or third-party packages have been added to the app, and no custom weights have been trained. TrackBenchmark can import normalized course proposals from another detector with `--predictions` and score them against the same private labels.

| Candidate | Verified upstream facts | Proposed role / remaining work |
| --- | --- | --- |
| [SAM 2](https://github.com/facebookresearch/sam2) | Promptable image/video segmentation. Upstream says checkpoints and training code use Apache 2.0. Python/PyTorch reference implementation. | Offline labeling/comparison teacher. Prompts and geometry selection still need evaluation; Intel Mac costs are unmeasured. |
| [MobileSAM](https://github.com/ChaoningZhang/MobileSAM) | Lightweight promptable SAM variant; repository lists Apache 2.0. | Candidate for a compact inference experiment. Validate exact checkpoint terms, preprocessing, export and iPhone costs before integration. |
| [EdgeSAM](https://github.com/chongzhou96/EdgeSAM) | Upstream supplies Core ML encoder/decoder packages and conversion scripts. [S-Lab License 1.0](https://github.com/chongzhou96/EdgeSAM/blob/master/LICENSE) permits non-commercial use; commercial use requires contacting contributors. | Technically convenient Core ML experiment, but license limits affect a future distributed product. No weights adopted. |

A segmentation mask is not automatically a logical RC course. Region prompting, outer/infield topology, gap uncertainty, marker/edge support and a uniquely supported transverse start/finish remain necessary. None of the upstream throughput claims establish performance on this iPhone or this app.

Evaluate pretrained inference before considering fine-tuning. Use independent course/session splits and score false accepted courses, missing gates and visible geometry, not only overlap on the one approved course. Online photos without trustworthy geometry labels are not an accuracy benchmark. Preserve source/checkpoint/license provenance for any later experiment.
