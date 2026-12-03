import json
import os
import re
import shutil

from BuildEnvironment import is_apple_silicon, call_executable, BuildEnvironment


def remove_directory(path):
    if os.path.isdir(path):
        shutil.rmtree(path)


def disable_xcode_infoplist_processing_for_bazel_frameworks(xcodeproj_path):
    """Avoid an Xcode 27 build-order conflict for framework products.

    Bazel already emits each framework's processed Info.plist. Xcode 27 runs
    ProcessInfoPlistFile before the Bazel copy phase and tries to overwrite the
    read-only Bazel tree artifact. The application target keeps its plist for
    Xcode validation; only framework target configurations are changed.
    """
    project_path = os.path.join(xcodeproj_path, 'project.pbxproj')
    with open(project_path, 'r') as file:
        contents = file.read()

    configuration_pattern = re.compile(
        r'(?ms)(^\t\t[0-9A-F]+ /\* (?:Debug|Release) \*/ = \{\n'
        r'\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = \{\n)'
        r'(.*?)'
        r'(^\t\t\t\};\n\t\t\tname = (?:Debug|Release);\n\t\t\};)'
    )

    def update_configuration(match):
        settings = match.group(2)
        if not re.search(r'^\t\t\t\tBAZEL_OUTPUTS_PRODUCT_BASENAME = .*\.framework;$', settings, re.MULTILINE):
            return match.group(0)
        settings = re.sub(r'^\t\t\t\t"?INFOPLIST_FILE[^;]*;\n', '', settings, flags=re.MULTILINE)
        return match.group(1) + settings + match.group(3)

    updated_contents = configuration_pattern.sub(update_configuration, contents)
    if updated_contents != contents:
        with open(project_path, 'w') as file:
            file.write(updated_contents)

def generate_xcodeproj(build_environment: BuildEnvironment, disable_extensions, disable_provisioning_profiles, include_release, generate_dsym, bazel_app_arguments, target_name):
    if '/' in target_name:
        app_target_spec = target_name.split('/')[0] + '/' + target_name.split('/')[1] + ':' + target_name.split('/')[1]
        app_target = target_name
        app_target_clean = app_target.replace('/', '_')
    else:
        app_target_spec = '{target}:{target}'.format(target=target_name)
        app_target = target_name
        app_target_clean = app_target.replace('/', '_')

    bazel_generate_arguments = [build_environment.bazel_path]

    bazel_generate_arguments += ['run', '//{}_xcodeproj'.format(app_target_spec)]

    # `disableStripping` is deliberately NOT passed here. The generated project maps its
    # Xcode configurations to compilation modes (see the `xcode_configurations` attribute
    # of `//Telegram:Telegram_xcodeproj`): Debug -> dbg, Release -> opt. `//Telegram:debug`
    # is `compilation_mode: dbg`, and `resolvedDisableStrippingSetting` already matches it,
    # so Debug builds keep their symbols — and their debugger and crash symbolication —
    # without the flag. Passing it unconditionally also suppressed StripFramework in
    # Release, which is the single largest contributor to the archive size.
    if target_name == 'Telegram':
        if disable_extensions:
            bazel_generate_arguments += ['--//{}:disableExtensions'.format(app_target)]

    project_bazel_arguments = []
    for argument in bazel_app_arguments:
        project_bazel_arguments.append(argument)

    if target_name == 'Telegram':
        if disable_extensions:
            project_bazel_arguments += ['--//{}:disableExtensions'.format(app_target)]

    project_bazel_arguments += ['--features=-swift.debug_prefix_map']
    # Xcode's generated framework targets copy Swift module metadata between
    # the Bazel and Xcode products. Keep source-info enabled for that project;
    # standalone Make.py debug builds still disable it for faster builds.
    project_bazel_arguments += ['--features=swift.emit_swiftsourceinfo']
    
    xcodeproj_bazelrc = os.path.join(build_environment.base_path, 'xcodeproj.bazelrc')
    if os.path.isfile(xcodeproj_bazelrc):
        os.unlink(xcodeproj_bazelrc)
    with open(xcodeproj_bazelrc, 'w') as file:
        for argument in project_bazel_arguments:
            file.write('build ' + argument + '\n')

    call_executable(bazel_generate_arguments)

    xcodeproj_name = 'Patchgram' if target_name == 'Telegram' else app_target_spec.split(':')[-1]
    xcodeproj_path = os.path.join(app_target_spec.split(':')[0], '{}.xcodeproj'.format(xcodeproj_name))
    disable_xcode_infoplist_processing_for_bazel_frameworks(xcodeproj_path)
    return xcodeproj_path


def generate(build_environment: BuildEnvironment, disable_extensions, disable_provisioning_profiles, include_release, generate_dsym, bazel_app_arguments, target_name) -> str:
    return generate_xcodeproj(build_environment, disable_extensions, disable_provisioning_profiles, include_release, generate_dsym, bazel_app_arguments, target_name)
